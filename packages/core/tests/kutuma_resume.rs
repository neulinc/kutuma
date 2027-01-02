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
    /// Changed files the user was asked about: ID, accepted size, offered size.
    changed: Vec<(String, u64, u64)>,
    /// What the receiver remembered while it was still asking.
    records_while_asking: Vec<resume::IncomingTransfer>,
    /// The user declines changed files.
    decline_changed: bool,
    /// The user does not answer.
    no_answer: bool,
    aborted: usize,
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
    let state = dirs.state();
    let log = seen.clone();

    tokio::spawn(async move {
        let mut resumable_sessions = std::collections::HashSet::new();
        let mut unanswered = Vec::new();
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
                    for file in &files {
                        if let Some(old) = file.old_size {
                            log.changed.push((file.dto.id.clone(), old, file.dto.size));
                            log.records_while_asking = resume::list(&state);
                        }
                    }
                    if log.no_answer {
                        unanswered.push(decision_tx);
                        continue;
                    }
                    // The server refuses files without a source, whatever the application says.
                    let decline = log.decline_changed;
                    let ids = files
                        .iter()
                        .filter(|f| !f.done && !(decline && f.old_size.is_some()))
                        .map(|f| f.dto.id.clone());
                    let _ = decision_tx.send(PrepareUploadDecisionV2::Accept(ids.collect()));
                }
                ServerEventV2::PrepareUploadAborted { .. } => log.lock().unwrap().aborted += 1,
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
        neusend_accounts: None,
    }
}

/// Starts a transfer; returns the session ID and the token of the file.
async fn start(client: &LsHttpClient, sender: &SelfSignedCert, port: u16, size: usize) -> (String, String) {
    start_request(client, port, payload(sender, size)).await
}

async fn start_request(client: &LsHttpClient, port: u16, request: PrepareUploadRequestDto) -> (String, String) {
    let response = client
        .prepare_upload_resumable(
            HTTPS,
            "127.0.0.1",
            port,
            None,
            request,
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
    interrupt_request(sender, server, dirs, payload(sender, data.len()), data, sent).await
}

/// [interrupt] of the file "f" of `request`.
async fn interrupt_request(
    sender: &SelfSignedCert,
    server: &Server,
    dirs: &Dirs,
    request: PrepareUploadRequestDto,
    data: &[u8],
    sent: usize,
) -> String {
    let (session, token) = start_request(&client(sender, server), server.handle.port(), request).await;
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

fn requested(id: &str, size: usize, changed: bool) -> ResumeRequestFileDto {
    ResumeRequestFileDto {
        id: id.to_string(),
        size: size as u64,
        changed,
    }
}

async fn ask(
    sender: &SelfSignedCert,
    server: &Server,
    transfer_id: &str,
    files: Vec<ResumeRequestFileDto>,
) -> Result<ResumeResponseDto, ClientError> {
    client(sender, server)
        .resume(
            HTTPS,
            "127.0.0.1",
            server.handle.port(),
            &ResumeRequestDto {
                transfer_id: transfer_id.to_string(),
                neusend_accounts: None,
                files,
            },
            CancellationToken::new(),
        )
        .await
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
                neusend_accounts: None,
                files: vec![requested("f", size, false)],
            },
            CancellationToken::new(),
        )
        .await
}

/// Uploads what is left of a file; `accepted` is the hash of the source the receiver agreed to.
async fn upload(
    sender: &SelfSignedCert,
    server: &Server,
    response: &ResumeResponseDto,
    id: &str,
    source: &Path,
    accepted: Option<&str>,
) -> Result<String, ClientError> {
    let state = &response.files[id];
    client(sender, server)
        .upload_resumable(
            HTTPS,
            "127.0.0.1",
            server.handle.port(),
            &response.session_id,
            ResumableUpload {
                file_id: id,
                token: state.token.as_deref().unwrap(),
                path: source,
                offset: state.offset,
                prefix_sha256: state.prefix_sha256.as_deref(),
                sha256: accepted,
            },
            |_| {},
            CancellationToken::new(),
        )
        .await
        .map(|sent| sent.sha256)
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
                sha256: None,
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

    let hash = upload(&sender, &second, &response, "f", &dirs.source(&data), Some(&sha256_hex(&data)))
        .await
        .unwrap();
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

        upload(&sender, &server, &response, "f", &dirs.source(&data), None).await.unwrap();
        assert_eq!(std::fs::read(dirs.saved("video.bin")).unwrap(), data);
        assert!(no_partials(&dirs));
    }
}

#[tokio::test]
async fn a_changed_source_needs_a_new_accept() {
    // The same size with other content, and another size.
    for size in [4_000_000, 4_500_000] {
        let dirs = Dirs::new();
        let server = server(&dirs, None).await;
        let sender = generate_self_signed().unwrap();
        let old = content(4_000_000, 3);
        let transfer = interrupt(&sender, &server, &dirs, &old, 1_000_000).await;
        let new = content(size, 4);

        let files = vec![requested("f", size, size == old.len())];
        let response = ask(&sender, &server, &transfer, files).await.unwrap();
        {
            let seen = server.seen.lock().unwrap();
            assert_eq!(seen.changed, [("f".to_string(), 4_000_000, size as u64)]);
            // Nothing is given up before the answer.
            let asking = &seen.records_while_asking[0].files["f"];
            assert_eq!((asking.size, asking.offset), (4_000_000, 1_000_000));
        }
        assert_eq!(response.files["f"].offset, 0);
        assert_eq!(
            response.files["f"].restart_reason.as_deref(),
            Some(resume::restart::SOURCE_CHANGED)
        );
        assert!(no_partials(&dirs));

        let accepted = sha256_hex(&new);
        let hash = upload(&sender, &server, &response, "f", &dirs.source(&new), Some(&accepted))
            .await
            .unwrap();
        assert_eq!(hash, accepted);
        assert_eq!(std::fs::read(dirs.saved("video.bin")).unwrap(), new);
        assert!(no_partials(&dirs));
    }
}

#[tokio::test]
async fn a_declined_change_discards_the_partial_and_the_other_files_continue() {
    let dirs = Dirs::new();
    let server = server(&dirs, None).await;
    let sender = generate_self_signed().unwrap();
    let data = content(3_000_000, 10);
    let other = content(1_000_000, 11);
    let mut request = payload(&sender, data.len());
    let mut second = request.files["f"].clone();
    second.id = "g".to_string();
    second.file_name = "notes.bin".to_string();
    second.size = other.len() as u64;
    request.files.insert("g".to_string(), second);
    let transfer = interrupt_request(&sender, &server, &dirs, request, &data, 1_000_000).await;

    server.seen.lock().unwrap().decline_changed = true;
    let files = vec![requested("f", 3_100_000, false), requested("g", other.len(), false)];
    let response = ask(&sender, &server, &transfer, files).await.unwrap();
    assert!(response.files["f"].declined && response.files["f"].token.is_none());
    assert!(!response.files["g"].declined);
    assert!(no_partials(&dirs));
    // The unchanged file was never a question.
    assert_eq!(server.seen.lock().unwrap().changed.len(), 1);

    let source = dirs.root.join("other.bin");
    std::fs::write(&source, &other).unwrap();
    upload(&sender, &server, &response, "g", &source, Some(&sha256_hex(&other)))
        .await
        .unwrap();
    assert_eq!(std::fs::read(dirs.saved("notes.bin")).unwrap(), other);
    assert!(!dirs.saved("video.bin").exists());

    // It stays declined: not asked again.
    let files = vec![requested("f", 3_100_000, false), requested("g", other.len(), false)];
    let again = ask(&sender, &server, &transfer, files).await.unwrap();
    assert!(again.files["f"].declined && again.files["g"].done);
    assert_eq!(server.seen.lock().unwrap().changed.len(), 1);
}

#[tokio::test]
async fn an_abandoned_question_changes_nothing() {
    let dirs = Dirs::new();
    let server = server(&dirs, None).await;
    let sender = generate_self_signed().unwrap();
    let data = content(2_000_000, 12);
    let transfer = interrupt(&sender, &server, &dirs, &data, 500_000).await;
    let before = resume::load(&dirs.state(), &transfer).unwrap();
    server.seen.lock().unwrap().no_answer = true;

    let cancel = CancellationToken::new();
    let request = ResumeRequestDto {
        transfer_id: transfer.clone(),
        neusend_accounts: None,
        files: vec![requested("f", 2_500_000, false)],
    };
    let client = client(&sender, &server);
    let waiting = client.resume(HTTPS, "127.0.0.1", server.handle.port(), &request, cancel.clone());
    let give_up = async {
        wait_for(|| server.seen.lock().unwrap().resumed == 1).await;
        cancel.cancel();
    };
    let (answer, ()) = tokio::join!(waiting, give_up);
    assert!(answer.is_err());
    wait_for(|| server.seen.lock().unwrap().aborted == 1).await;

    let after = resume::load(&dirs.state(), &transfer).unwrap();
    assert_eq!(after.files, before.files);
    assert_eq!(std::fs::read(dirs.saved("video.bin.kutumapart")).unwrap(), data[..500_000]);

    // The receiver is free again, and an unchanged source still resumes.
    server.seen.lock().unwrap().no_answer = false;
    let response = ask_resume(&sender, &server, &transfer, data.len()).await.unwrap();
    assert_eq!(response.files["f"].offset, 500_000);
}

#[tokio::test]
async fn a_file_that_changes_while_it_is_sent_is_not_completed() {
    let dirs = Dirs::new();
    let server = server(&dirs, None).await;
    let sender = generate_self_signed().unwrap();
    let data = content(2_000_000, 13);
    let transfer = interrupt(&sender, &server, &dirs, &data, 500_000).await;
    let accepted = sha256_hex(&data);

    // Changed after the check: after the part already sent, then within it.
    for changed_byte in [1_500_000, 10] {
        let mut new = data.clone();
        new[changed_byte] ^= 1;
        let response = ask_resume(&sender, &server, &transfer, data.len()).await.unwrap();
        let sent = upload(&sender, &server, &response, "f", &dirs.source(&new), Some(&accepted)).await;
        assert!(sent.is_err());
        assert!(!dirs.saved("video.bin").exists());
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
        neusend_accounts: None,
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
    upload(&sender, &server, &response, "f", &dirs.source(&data), None).await.unwrap();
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
