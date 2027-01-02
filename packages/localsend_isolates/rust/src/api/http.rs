use crate::api::cancel::RsCancellationToken;
use crate::api::stream;
use crate::frb_generated::StreamSink;
use flutter_rust_bridge::frb;
pub use localsend::http::client::{ClientError, LsHttpClientVersion};
pub use localsend::http::dto::{
    PrepareUploadRequestDto, PrepareUploadResponseDto, PrepareUploadResult, RegisterDto,
    RegisterResponseDto,
};
use localsend::http::client::ResumableUpload;
use localsend::http::dto_v2::{ResumeRequestDto, ResumeRequestFileDto};
use localsend::model::discovery::ProtocolType;
use localsend::util::error::ErrorChain;

pub struct RsHttpClient {
    inner: localsend::http::client::LsHttpClient,
}

/// Creates an HTTP client.
///
/// `expected_fingerprint` pins the peer to the certificate with that SHA-256
/// fingerprint (uppercase hex). It is enforced during the TLS handshake, so a
/// peer that does not present the expected certificate never receives the
/// request. Pass `None` only for discovery, where the peer is not known yet.
#[frb(sync)]
pub fn create_client(
    private_key: String,
    cert: String,
    version: LsHttpClientVersion,
    expected_fingerprint: Option<String>,
    timeout_ms: Option<u32>,
) -> Result<RsHttpClient, RsHttpClientError> {
    let inner = localsend::http::client::LsHttpClient::new(
        &private_key,
        &cert,
        version,
        expected_fingerprint,
        timeout_ms.map(|ms| std::time::Duration::from_millis(ms as u64)),
    )
    .map_err(RsHttpClientError::from)?;

    Ok(RsHttpClient { inner })
}

impl RsHttpClient {
    pub async fn register(
        &self,
        protocol: ProtocolType,
        ip: &str,
        port: u16,
        payload: RegisterDto,
    ) -> Result<ResultWithPublicKeyRegisterResponseDto, RsHttpClientError> {
        let response = self
            .inner
            .register(protocol, ip, port, payload)
            .await
            .map_err(RsHttpClientError::from)?;

        Ok(ResultWithPublicKeyRegisterResponseDto {
            public_key: response.public_key,
            cert_fingerprint: response.cert_fingerprint,
            body: response.body,
        })
    }

    pub async fn prepare_upload(
        &self,
        protocol: ProtocolType,
        ip: &str,
        port: u16,
        payload: PrepareUploadRequestDto,
        public_key: Option<String>,
        pin: Option<String>,
        resume: bool,
        cancel_token: &RsCancellationToken,
    ) -> Result<PrepareUploadResult, RsHttpClientError> {
        let cancel = cancel_token.inner.clone();
        let pin = pin.as_deref();
        let response = match resume {
            true => {
                self.inner
                    .prepare_upload_resumable(protocol, ip, port, public_key, payload, pin, cancel)
                    .await
            }
            false => {
                self.inner
                    .prepare_upload(protocol, ip, port, public_key, payload, pin, cancel)
                    .await
            }
        }
        .map_err(RsHttpClientError::from)?;

        Ok(response)
    }

    /// Uploads a single file, emitting [RsUploadEvent]s on [sink].
    ///
    /// Failures are emitted as [RsUploadEvent::Failed] instead of being
    /// returned: flutter_rust_bridge discards the returned `Result` of
    /// functions taking a [StreamSink], so a returned error would become an
    /// uncaught async error killing the calling isolate.
    pub async fn upload(
        &self,
        sink: StreamSink<RsUploadEvent>,
        protocol: ProtocolType,
        ip: &str,
        port: u16,
        public_key: Option<String>,
        session_id: &str,
        file_id: &str,
        token: &str,
        binary: Option<stream::Dart2RustStreamReceiver>,
        path: Option<String>,
        file_descriptor: Option<i32>,
        content_length: u64,
        cancel_token: &RsCancellationToken,
    ) {
        let result = async {
            let content = resolve_file_content(binary, path, file_descriptor)?;
            let last_emit = std::cell::Cell::new(None::<std::time::Instant>);
            let progress_sink = sink.clone();
            let progress = move |sent| {
                let now = std::time::Instant::now();
                let is_final = sent >= content_length;
                if !is_final {
                    if let Some(last) = last_emit.get() {
                        if now.duration_since(last) < std::time::Duration::from_millis(20) {
                            return;
                        }
                    }
                }
                last_emit.set(Some(now));
                let progress = if content_length == 0 {
                    1.0
                } else {
                    (sent as f64 / content_length as f64).min(1.0)
                };
                let _ = progress_sink.add(RsUploadEvent::Progress { progress });
            };

            let sha256 = self
                .inner
                .upload(
                    protocol,
                    ip,
                    port,
                    public_key,
                    session_id,
                    file_id,
                    token,
                    content,
                    progress,
                    cancel_token.inner.clone(),
                )
                .await
                .map_err(RsHttpClientError::from)?;

            Ok(sha256)
        }
        .await;

        let _ = sink.add(match result {
            Ok(sha256) => RsUploadEvent::Sent { sha256 },
            Err(error) => RsUploadEvent::Failed { error },
        });
    }

    /// Kutuma: asks the receiver to continue an unfinished transfer.
    pub async fn resume_transfer(
        &self,
        protocol: ProtocolType,
        ip: &str,
        port: u16,
        transfer_id: String,
        files: Vec<RsResumeSource>,
        cancel_token: &RsCancellationToken,
    ) -> Result<RsResumeAnswer, RsHttpClientError> {
        let request = ResumeRequestDto {
            transfer_id,
            neusend_accounts: Some(1),
            files: files
                .into_iter()
                .map(|f| ResumeRequestFileDto {
                    id: f.id,
                    size: f.size,
                    changed: f.changed,
                })
                .collect(),
        };
        let response = self
            .inner
            .resume(protocol, ip, port, &request, cancel_token.inner.clone())
            .await
            .map_err(RsHttpClientError::from)?;
        Ok(RsResumeAnswer {
            session_id: response.session_id,
            receipts: response.neusend_receipt == Some(1),
            accounts: response.neusend_accounts == Some(1),
            account: response.neusend_account,
            files: response
                .files
                .into_iter()
                .map(|(id, state)| RsResumeState {
                    id,
                    done: state.done,
                    declined: state.declined,
                    token: state.token,
                    offset: state.offset,
                    prefix_sha256: state.prefix_sha256,
                    restart_reason: state.restart_reason,
                })
                .collect(),
        })
    }

    /// Kutuma: sends a file of a resumable session and has the receiver check it. Failures are emitted on [sink].
    pub async fn upload_resumable(
        &self,
        sink: StreamSink<RsResumableUploadEvent>,
        protocol: ProtocolType,
        ip: &str,
        port: u16,
        session_id: &str,
        file_id: &str,
        token: &str,
        path: String,
        offset: u64,
        prefix_sha256: Option<String>,
        sha256: Option<String>,
        content_length: u64,
        cancel_token: &RsCancellationToken,
    ) {
        let progress_sink = sink.clone();
        let last_emit = std::sync::Mutex::new(None::<std::time::Instant>);
        let progress = move |sent: u64| {
            let now = std::time::Instant::now();
            let mut last_emit = last_emit.lock().expect("not poisoned");
            let soon = last_emit
                .is_some_and(|last| now.duration_since(last) < std::time::Duration::from_millis(20));
            if soon && sent < content_length {
                return;
            }
            *last_emit = Some(now);
            let _ = progress_sink.add(RsResumableUploadEvent::Progress {
                progress: (sent as f64 / content_length.max(1) as f64).min(1.0),
            });
        };
        let result = self
            .inner
            .upload_resumable(
                protocol,
                ip,
                port,
                session_id,
                ResumableUpload {
                    file_id,
                    token,
                    path: std::path::Path::new(&path),
                    offset,
                    prefix_sha256: prefix_sha256.as_deref(),
                    sha256: sha256.as_deref(),
                },
                progress,
                cancel_token.inner.clone(),
            )
            .await;
        let _ = sink.add(match result {
            Ok(sent) => RsResumableUploadEvent::Sent {
                sha256: sent.sha256,
            },
            Err(error) => RsResumableUploadEvent::Failed {
                error: error.into(),
            },
        });
    }

    /// Kutuma: sends this device's signed receipt statement and returns the
    /// receiver's. The answer is unchecked, see `accept_receipt`.
    pub async fn post_receipt(
        &self,
        protocol: ProtocolType,
        ip: &str,
        port: u16,
        session_id: &str,
        body: String,
    ) -> Result<String, RsHttpClientError> {
        self.inner
            .post_receipt(protocol, ip, port, session_id, body)
            .await
            .map_err(RsHttpClientError::from)
    }

    pub async fn cancel(
        &self,
        protocol: ProtocolType,
        ip: &str,
        port: u16,
        session_id: &str,
    ) -> Result<(), RsHttpClientError> {
        self.inner
            .cancel(protocol, ip, port, session_id)
            .await
            .map_err(RsHttpClientError::from)?;

        Ok(())
    }
}

fn resolve_file_content(
    binary: Option<stream::Dart2RustStreamReceiver>,
    path: Option<String>,
    file_descriptor: Option<i32>,
) -> Result<localsend::model::transfer::FileContent, RsHttpClientError> {
    match (binary, path, file_descriptor) {
        (Some(binary), None, None) => Ok(localsend::model::transfer::FileContent::Stream(
            binary.receiver,
        )),
        (None, Some(path), None) => Ok(localsend::model::transfer::FileContent::Path(path.into())),
        (None, None, Some(file_descriptor)) => {
            #[cfg(target_os = "android")]
            {
                Ok(localsend::model::transfer::FileContent::Fd(file_descriptor))
            }
            #[cfg(not(target_os = "android"))]
            {
                let _ = file_descriptor;
                Err(RsHttpClientError::Other(
                    "File descriptors are only supported on Android".into(),
                ))
            }
        }
        _ => Err(RsHttpClientError::Other(
            "Exactly one upload content source must be provided".into(),
        )),
    }
}

/// Kutuma: a source file of a transfer to resume.
pub struct RsResumeSource {
    pub id: String,
    pub size: u64,
    /// Not what the receiver accepted: it has to accept the file again.
    pub changed: bool,
}

pub struct RsResumeAnswer {
    pub session_id: String,
    pub receipts: bool,
    /// The receiver understands Windows account notes.
    pub accounts: bool,
    pub account: Option<String>,
    pub files: Vec<RsResumeState>,
}

pub struct RsResumeState {
    pub id: String,
    pub done: bool,
    /// The changed file was not accepted: it is no longer part of the transfer.
    pub declined: bool,
    pub token: Option<String>,
    pub offset: u64,
    pub prefix_sha256: Option<String>,
    pub restart_reason: Option<String>,
}

#[derive(Clone)]
pub enum RsResumableUploadEvent {
    Progress { progress: f64 },
    Sent { sha256: String },
    Failed { error: RsHttpClientError },
}

/// An event emitted while a file is being uploaded by [RsHttpClient::upload].
#[derive(Clone)]
pub enum RsUploadEvent {
    /// The upload progress as a fraction (0.0 to 1.0). Throttled.
    Progress { progress: f64 },

    /// The file was accepted by the receiver. Carries the SHA-256 (lowercase
    /// hex) of the bytes that were sent. Always the last event of the stream.
    Sent { sha256: String },

    /// The upload failed. Always the last event of the stream.
    Failed { error: RsHttpClientError },
}

#[derive(Clone)]
pub enum RsHttpClientError {
    StatusCode {
        status: u16,
        message: Option<String>,
    },

    /// The request got no response: the connection could not be established
    /// (refused, timed out, failed TLS handshake) or broke before the peer
    /// answered. Carries the reason, for display.
    Unreachable(String),

    /// Another error of the transport: the peer answered, but its response
    /// could not be read.
    Reqwest(String),
    Json(String),
    Io(String),
    Other(String),
}

impl From<ClientError> for RsHttpClientError {
    fn from(e: ClientError) -> Self {
        // reqwest errors include the request URL, which may carry the PIN.
        let e = match e {
            ClientError::Reqwest(e) => ClientError::Reqwest(e.without_url()),
            e => e,
        };
        if e.is_unreachable() {
            return RsHttpClientError::Unreachable(ErrorChain(&e).to_string());
        }
        match e {
            ClientError::StatusCode(e) => RsHttpClientError::StatusCode {
                status: e.status,
                message: e.message,
            },
            ClientError::Reqwest(e) => RsHttpClientError::Reqwest(ErrorChain(&e).to_string()),
            ClientError::Json(e) => RsHttpClientError::Json(e.to_string()),
            ClientError::Io(e) => RsHttpClientError::Io(e.to_string()),
            ClientError::Other(e) => RsHttpClientError::Other(e.to_string()),
            ClientError::Cancelled => RsHttpClientError::Other("Upload cancelled".to_string()),
        }
    }
}

#[frb(mirror(LsHttpClientVersion))]
pub enum _LsHttpClientVersion {
    V2,
    V3,
}

#[frb(mirror(PrepareUploadResult))]
pub struct _PrepareUploadResult {
    pub status_code: u16,
    pub response: Option<PrepareUploadResponseDto>,
}

pub struct ResultWithPublicKeyRegisterResponseDto {
    pub public_key: Option<String>,

    /// The SHA-256 fingerprint (uppercase hex) of the peer certificate.
    /// Only available in HTTPS mode, where it is the peer's identity and
    /// overrules the fingerprint claimed in the body.
    pub cert_fingerprint: Option<String>,

    pub body: RegisterResponseDto,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn error_does_not_expose_the_pin() {
        let cert = localsend::crypto::cert::generate_self_signed().unwrap();
        let client = create_client(
            cert.private_key_pem,
            cert.certificate_pem,
            LsHttpClientVersion::V2,
            Some(cert.fingerprint.clone()),
            None,
        )
        .unwrap_or_else(|_| panic!("failed to create client"));
        // Accept and immediately close the connection so the TLS handshake fails.
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = tokio::spawn(async move {
            let _ = listener.accept().await;
        });
        let payload = PrepareUploadRequestDto {
            info: RegisterDto {
                alias: "Test".into(),
                version: "2.1".into(),
                device_model: None,
                device_type: None,
                token: cert.fingerprint,
                port: 53317,
                protocol: ProtocolType::Https,
                has_web_interface: false,
            },
            files: Default::default(),
            neusend_accounts: None,
        };

        let result = tokio::time::timeout(
            std::time::Duration::from_secs(5),
            client.prepare_upload(
                ProtocolType::Https,
                "127.0.0.1",
                port,
                payload,
                None,
                Some("test-pin-112233".into()),
                false,
                &crate::api::cancel::create_cancellation_token(),
            ),
        )
        .await
        .expect("request must fail promptly");
        server.abort();

        let message = match result {
            Err(RsHttpClientError::Unreachable(message) | RsHttpClientError::Reqwest(message)) => {
                message
            }
            _ => panic!("expected a transport error"),
        };
        assert!(!message.contains("test-pin-112233"), "{message}");
        assert!(!message.contains("pin="), "{message}");
    }
}
