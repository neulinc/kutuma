//! Kutuma (Modified by Neulinc: new file): resuming interrupted transfers, end to end over TLS.
#![cfg(feature = "http")]

use bytes::Bytes;
use localsend::crypto::cert::{generate_self_signed, SelfSignedCert};
use localsend::crypto::hash::sha256_hex;
use localsend::http::client::{
    ClientError, LsHttpClient, LsHttpClientV2, LsHttpClientVersion, ResumableUpload,
};
use localsend::http::dto::{PrepareUploadRequestDto, RegisterDto};
use localsend::http::dto_v2::{ResumeRequestDto, ResumeRequestFileDto, ResumeResponseDto};
use localsend::http::server::common::resume;
use localsend::http::server::common::save::{FileUploadTarget, ResumableResult};
use localsend::http::server::v2::{PrepareUploadDecisionV2, ServerEventV2};
use localsend::http::server::web::WebConfig;
use localsend::http::server::{start_with_port, ServerConfigV2, ServerHandle, TlsConfig};
use localsend::http::state::ClientInfo;
use localsend::model::discovery::ProtocolType;
use localsend::model::transfer::FileDto;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::sync::{mpsc, oneshot};
use tokio_util::sync::CancellationToken;

const HTTPS: ProtocolType = ProtocolType::Https;

struct Dirs {
    root: PathBuf,
}

impl Dirs {
    fn new() -> Self {
        let root = std::env::temp_dir().join(format!("kutuma-resume-e2e-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(root.join("save")).unwrap();
        Self { root }
    }

    fn state(&self) -> PathBuf {
        self.root.join("state")
    }

    fn saved(&self, name: &str) -> PathBuf {
        self.root.join("save").join(name)
    }

    fn source(&self, content: &[u8]) -> PathBuf {
        let path = self.root.join("source.bin");
        std::fs::write(&path, content).unwrap();
        path
    }
}

impl Drop for Dirs {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.root);
    }
}

/// What the application was told.
#[derive(Default)]
struct Seen {
    /// Requests the user would be asked about.
    asked: usize,
    resumed: usize,
    restarts: Vec<String>,
    results: Vec<ResumableResult>,
}

struct Server {
    handle: ServerHandle,
    identity: SelfSignedCert,
    seen: Arc<Mutex<Seen>>,
    stop: Option<oneshot::Sender<()>>,
}

impl Server {
    async fn stop(mut self) -> SelfSignedCert {
        let _ = self.stop.take().unwrap().send(());
        self.handle.wait_stopped().await;
        self.identity
    }
}

/// An application that accepts everything and saves into `dirs`.
async fn server(dirs: &Dirs, identity: Option<SelfSignedCert>) -> Server {
    let identity = identity.unwrap_or_else(|| generate_self_signed().unwrap());
    let seen = Arc::new(Mutex::new(Seen::default()));
    let (event_tx, mut events) = mpsc::channel(16);
    let (stop_tx, stop_rx) = oneshot::channel();
    let save = dirs.root.join("save");
    let log = seen.clone();

    tokio::spawn(async move {
        let mut resumable_sessions = std::collections::HashSet::new();
        while let Some(event) = events.recv().await {
            match event {
                ServerEventV2::PrepareUpload {
                    session_id,
                    files,
                    decision_tx,
                    resumable,
                    ..
                } => {
                    log.lock().unwrap().asked += 1;
                    if resumable {
                        resumable_sessions.insert(session_id);
                    }
                    let _ = decision_tx
                        .send(PrepareUploadDecisionV2::Accept(files.into_keys().collect()));
                }
                ServerEventV2::Resume {
                    session_id,
                    files,
                    decision_tx,
                    ..
                } => {
                    let mut log = log.lock().unwrap();
                    log.resumed += 1;
                    log.restarts
                        .extend(files.iter().filter_map(|f| f.restart_reason.clone()));
                    resumable_sessions.insert(session_id);
                    // The server refuses files without a source, whatever the application says.
                    let ids = files.iter().filter(|f| !f.done).map(|f| f.dto.id.clone());
                    let _ = decision_tx.send(PrepareUploadDecisionV2::Accept(ids.collect()));
                }
                ServerEventV2::FileUpload {
                    session_id,
                    file,
                    target_tx,
                    ..
                } => {
                    let path = save.join(&file.file_name);
                    if resumable_sessions.contains(&session_id) {
                        let (result_tx, result_rx) = oneshot::channel();
                        let _ = target_tx.send(FileUploadTarget::Resumable {
                            path,
                            result_tx,
                            progress_tx: None,
                        });
                        let log = log.clone();
                        tokio::spawn(async move {
                            if let Ok(result) = result_rx.await {
                                log.lock().unwrap().results.push(result);
                            }
                        });
                    } else {
                        let (result_tx, _) = oneshot::channel();
                        let _ = target_tx.send(FileUploadTarget::Path {
                            path,
                            result_tx,
                            progress_tx: None,
                        });
                    }
                }
                _ => {}
            }
        }
    });

    let handle = start_with_port(
        0,
        Some(TlsConfig {
            cert: identity.certificate_pem.clone(),
            private_key: identity.private_key_pem.clone(),
        }),
        ClientInfo {
            alias: "B".to_string(),
            version: "2.2".to_string(),
            device_model: None,
            device_type: None,
            token: identity.fingerprint.clone(),
        },
        None,
        Some(ServerConfigV2 {
            pin: None,
            verify_checksums: true,
            event_tx,
            receipts: true,
            resume_dir: Some(dirs.state()),
        }),
        WebConfig::default(),
        stop_rx,
    )
    .await
    .unwrap();

    Server {
        handle,
        identity,
        seen,
        stop: Some(stop_tx),
    }
}

fn client(sender: &SelfSignedCert, server: &Server) -> LsHttpClient {
    LsHttpClient::new(
        &sender.private_key_pem,
        &sender.certificate_pem,
        LsHttpClientVersion::V2,
        Some(server.identity.fingerprint.clone()),
        None,
    )
    .unwrap()
}

fn content(len: usize, seed: u8) -> Vec<u8> {
    (0..len).map(|i| (i % 251) as u8 ^ seed).collect()
}

fn payload(sender: &SelfSignedCert, size: usize) -> PrepareUploadRequestDto {
    let file = FileDto {
        id: "f".to_string(),
        file_name: "video.bin".to_string(),
        size: size as u64,
        file_type: "application/octet-stream".to_string(),
        sha256: None,
        preview: None,
        metadata: None,
    };
    PrepareUploadRequestDto {
        info: RegisterDto {
            alias: "A".to_string(),
            version: "2.2".to_string(),
            device_model: None,
            device_type: None,
            token: sender.fingerprint.clone(),
            port: 53317,
            protocol: HTTPS,
            has_web_interface: false,
        },
        files: [("f".to_string(), file)].into(),
    }
}

/// Starts a transfer; returns the session ID and the token of the file.
async fn start(client: &LsHttpClient, sender: &SelfSignedCert, port: u16, size: usize) -> (String, String) {
    let response = client
        .prepare_upload_resumable(
            HTTPS,
            "127.0.0.1",
            port,
            None,
            payload(sender, size),
            None,
            CancellationToken::new(),
        )
        .await
        .unwrap()
        .response
        .unwrap();
    assert_eq!(response.neusend_resume, Some(1));
    (response.session_id, response.files["f"].clone())
}

/// Sends the first `sent` bytes and then loses the connection. Returns once the receiver has stored them.
async fn interrupt(
    sender: &SelfSignedCert,
    server: &Server,
    dirs: &Dirs,
    data: &[u8],
    sent: usize,
) -> String {
    let (session, token) = start(
        &client(sender, server),
        sender,
        server.handle.port(),
        data.len(),
    )
    .await;
    let v2 = LsHttpClientV2::try_new(
        &sender.private_key_pem,
        &sender.certificate_pem,
        Some(server.identity.fingerprint.clone()),
        None,
    )
    .unwrap();
    let chunk = Bytes::copy_from_slice(&data[..sent]);
    let body = reqwest_body(chunk);
    v2.upload_at(
        HTTPS,
        "127.0.0.1",
        server.handle.port(),
        &session,
        "f",
        &token,
        0,
        body,
        CancellationToken::new(),
    )
    .await
    .unwrap_err();

    wait_for(|| {
        resume::list(&dirs.state())
            .first()
            .is_some_and(|r| r.files["f"].offset > 0)
            && !server.seen.lock().unwrap().results.is_empty()
    })
    .await;
    session
}

/// A body that delivers `chunk` and then fails, like a dropped network.
fn reqwest_body(chunk: Bytes) -> localsend::reqwest::Body {
    let first = futures_util::stream::once(async move { Ok::<_, std::io::Error>(chunk) });
    let then = futures_util::stream::once(async {
        tokio::time::sleep(Duration::from_millis(300)).await;
        Err::<Bytes, _>(std::io::Error::other("network gone"))
    });
    localsend::reqwest::Body::wrap_stream(futures_util::StreamExt::chain(first, then))
}

async fn wait_for(done: impl Fn() -> bool) {
    for _ in 0..200 {
        if done() {
            return;
        }
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    panic!("timed out");
}

async fn ask_resume(
    sender: &SelfSignedCert,
    server: &Server,
    transfer_id: &str,
    size: usize,
) -> Result<ResumeResponseDto, ClientError> {
    client(sender, server)
        .resume(
            HTTPS,
            "127.0.0.1",
            server.handle.port(),
            &ResumeRequestDto {
                transfer_id: transfer_id.to_string(),
                files: vec![ResumeRequestFileDto {
                    id: "f".to_string(),
                    size: size as u64,
                }],
            },
            CancellationToken::new(),
        )
        .await
}

/// Uploads what is left; returns the restart reason the sender saw and the number of bytes counted as sent before it.
async fn finish_upload(
    sender: &SelfSignedCert,
    server: &Server,
    response: &ResumeResponseDto,
    source: &Path,
    source_changed: bool,
) -> (String, Option<&'static str>) {
    let state = &response.files["f"];
    let sent = client(sender, server)
        .upload_resumable(
            HTTPS,
            "127.0.0.1",
            server.handle.port(),
            &response.session_id,
            ResumableUpload {
                file_id: "f",
                token: state.token.as_deref().unwrap(),
                path: source,
                offset: state.offset,
                prefix_sha256: state.prefix_sha256.as_deref(),
                source_changed,
            },
            |_| {},
            CancellationToken::new(),
        )
        .await
        .unwrap();
    (sent.sha256, sent.restarted)
}

fn status(result: Result<ResumeResponseDto, ClientError>) -> u16 {
    match result {
        Err(ClientError::StatusCode(e)) => e.status,
        other => panic!("expected a status error, got {other:?}"),
    }
}

fn no_partials(dirs: &Dirs) -> bool {
    std::fs::read_dir(dirs.root.join("save"))
        .unwrap()
        .all(|e| !e.unwrap().path().to_string_lossy().ends_with(".kutumapart"))
}

#[tokio::test]
async fn an_uninterrupted_transfer_never_replaces_a_file() {
    let dirs = Dirs::new();
    let server = server(&dirs, None).await;
    let sender = generate_self_signed().unwrap();
    let data = content(3_000_000, 0);
    std::fs::write(dirs.saved("video.bin"), b"mine").unwrap();

    let client = client(&sender, &server);
    let (session, token) = start(&client, &sender, server.handle.port(), data.len()).await;
    let sent = client
        .upload_resumable(
            HTTPS,
            "127.0.0.1",
            server.handle.port(),
            &session,
            ResumableUpload {
                file_id: "f",
                token: &token,
                path: &dirs.source(&data),
                offset: 0,
                prefix_sha256: None,
                source_changed: false,
            },
            |_| {},
            CancellationToken::new(),
        )
        .await
        .unwrap();

    assert_eq!(sent.sha256, sha256_hex(&data));
    assert_eq!(std::fs::read(dirs.saved("video.bin")).unwrap(), b"mine");
    assert_eq!(std::fs::read(dirs.saved("video (2).bin")).unwrap(), data);
    assert!(no_partials(&dirs));
}

#[tokio::test]
async fn an_interrupted_transfer_continues_after_a_restart_without_asking_again() {
    let dirs = Dirs::new();
    let first = server(&dirs, None).await;
    let sender = generate_self_signed().unwrap();
    let data = content(6_000_000, 1);
    let transfer = interrupt(&sender, &first, &dirs, &data, 2_000_000).await;

    // Only the partial is there, under its own extension.
    assert!(!dirs.saved("video.bin").exists());
    let partial = dirs.saved("video.bin.kutumapart");
    assert_eq!(std::fs::read(&partial).unwrap(), data[..2_000_000]);

    // Both apps restart.
    let identity = first.stop().await;
    let second = server(&dirs, Some(identity)).await;
    let response = ask_resume(&sender, &second, &transfer, data.len()).await.unwrap();
    assert_ne!(response.session_id, transfer);
    assert_eq!(response.files["f"].offset, 2_000_000);

    let (hash, restarted) =
        finish_upload(&sender, &second, &response, &dirs.source(&data), false).await;
    assert_eq!(restarted, None);
    assert_eq!(hash, sha256_hex(&data));
    assert_eq!(std::fs::read(dirs.saved("video.bin")).unwrap(), data);
    assert!(no_partials(&dirs));
    let seen = second.seen.lock().unwrap();
    assert_eq!((seen.asked, seen.resumed), (0, 1));
    drop(seen);

    // What arrived is not sent again.
    let again = ask_resume(&sender, &second, &transfer, data.len()).await.unwrap();
    assert!(again.files["f"].done);
}

#[tokio::test]
async fn a_tampered_or_deleted_partial_starts_over() {
    for (delete, reason) in [
        (false, resume::restart::PARTIAL_ALTERED),
        (true, resume::restart::PARTIAL_MISSING),
    ] {
        let dirs = Dirs::new();
        let server = server(&dirs, None).await;
        let sender = generate_self_signed().unwrap();
        let data = content(4_000_000, 2);
        let transfer = interrupt(&sender, &server, &dirs, &data, 1_000_000).await;
        let partial = dirs.saved("video.bin.kutumapart");
        match delete {
            true => std::fs::remove_file(&partial).unwrap(),
            false => std::fs::write(&partial, content(1_000_000, 99)).unwrap(),
        }

        let response = ask_resume(&sender, &server, &transfer, data.len()).await.unwrap();
        assert_eq!(response.files["f"].offset, 0);
        assert_eq!(response.files["f"].restart_reason.as_deref(), Some(reason));
        assert_eq!(server.seen.lock().unwrap().restarts, [reason]);

        finish_upload(&sender, &server, &response, &dirs.source(&data), false).await;
        assert_eq!(std::fs::read(dirs.saved("video.bin")).unwrap(), data);
        assert!(no_partials(&dirs));
    }
}

#[tokio::test]
async fn a_changed_source_starts_over() {
    // Same size and other content, a newer modification time, and another size.
    for (size, flagged) in [(4_000_000, false), (4_000_000, true), (4_500_000, false)] {
        let dirs = Dirs::new();
        let server = server(&dirs, None).await;
        let sender = generate_self_signed().unwrap();
        let old = content(4_000_000, 3);
        let transfer = interrupt(&sender, &server, &dirs, &old, 1_000_000).await;
        let new = match flagged {
            true => old.clone(),
            false => content(size, 4),
        };

        let response = ask_resume(&sender, &server, &transfer, new.len()).await.unwrap();
        let (hash, restarted) =
            finish_upload(&sender, &server, &response, &dirs.source(&new), flagged).await;

        // A new size is noticed by the receiver, anything else by the sender.
        let by_receiver = response.files["f"].restart_reason.as_deref();
        assert_eq!(
            restarted.or(by_receiver),
            Some(resume::restart::SOURCE_CHANGED)
        );
        assert_eq!(hash, sha256_hex(&new));
        assert_eq!(std::fs::read(dirs.saved("video.bin")).unwrap(), new);
        assert!(no_partials(&dirs));
    }
}

#[tokio::test]
async fn only_the_original_device_can_resume() {
    let dirs = Dirs::new();
    let server = server(&dirs, None).await;
    let sender = generate_self_signed().unwrap();
    let data = content(2_000_000, 5);
    let transfer = interrupt(&sender, &server, &dirs, &data, 500_000).await;

    let other = generate_self_signed().unwrap();
    assert_eq!(status(ask_resume(&other, &server, &transfer, data.len()).await), 403);
    let unknown = uuid::Uuid::new_v4().to_string();
    assert_eq!(status(ask_resume(&sender, &server, &unknown, data.len()).await), 403);
    assert_eq!(server.seen.lock().unwrap().resumed, 0);
    assert!(dirs.saved("video.bin.kutumapart").exists());

    // Discarding deletes the partial, after which there is nothing to resume.
    resume::discard(&dirs.state(), &transfer);
    assert!(no_partials(&dirs));
    assert_eq!(status(ask_resume(&sender, &server, &transfer, data.len()).await), 403);
}

#[tokio::test]
async fn a_source_that_is_gone_is_reported_and_not_accepted() {
    let dirs = Dirs::new();
    let server = server(&dirs, None).await;
    let sender = generate_self_signed().unwrap();
    let data = content(2_000_000, 8);
    let transfer = interrupt(&sender, &server, &dirs, &data, 500_000).await;

    let request = ResumeRequestDto {
        transfer_id: transfer,
        files: Vec::new(),
    };
    let response = client(&sender, &server)
        .resume(HTTPS, "127.0.0.1", server.handle.port(), &request, CancellationToken::new())
        .await
        .unwrap();

    assert!(response.files.is_empty());
    assert_eq!(server.seen.lock().unwrap().restarts, [resume::restart::SOURCE_MISSING]);
}

#[tokio::test]
async fn resuming_replaces_the_session_that_hangs() {
    let dirs = Dirs::new();
    let server = server(&dirs, None).await;
    let sender = generate_self_signed().unwrap();
    let data = content(2_000_000, 6);
    // Accepted, but nothing is ever uploaded: the session stays.
    let (transfer, _) = start(
        &client(&sender, &server),
        &sender,
        server.handle.port(),
        data.len(),
    )
    .await;

    let response = ask_resume(&sender, &server, &transfer, data.len()).await.unwrap();
    finish_upload(&sender, &server, &response, &dirs.source(&data), false).await;
    assert_eq!(std::fs::read(dirs.saved("video.bin")).unwrap(), data);
}

#[tokio::test]
async fn a_sender_without_resume_is_served_as_before() {
    let dirs = Dirs::new();
    let server = server(&dirs, None).await;
    let sender = generate_self_signed().unwrap();
    let data = content(100_000, 7);
    let client = client(&sender, &server);
    let response = client
        .prepare_upload(
            HTTPS,
            "127.0.0.1",
            server.handle.port(),
            None,
            payload(&sender, data.len()),
            None,
            CancellationToken::new(),
        )
        .await
        .unwrap()
        .response
        .unwrap();
    assert_eq!(response.neusend_resume, None);

    let (tx, rx) = mpsc::channel(1);
    tx.send(Bytes::from(data.clone())).await.unwrap();
    drop(tx);
    client
        .upload(
            HTTPS,
            "127.0.0.1",
            server.handle.port(),
            None,
            &response.session_id,
            "f",
            &response.files["f"],
            localsend::model::transfer::FileContent::Stream(rx),
            |_| {},
            CancellationToken::new(),
        )
        .await
        .unwrap();

    assert_eq!(std::fs::read(dirs.saved("video.bin")).unwrap(), data);
    assert!(resume::list(&dirs.state()).is_empty());
}
