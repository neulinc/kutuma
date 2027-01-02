//! Kutuma transfer receipts over a real TLS connection (Modified by Neulinc: new file).

use localsend::crypto::cert::{generate_self_signed, SelfSignedCert};
use localsend::http::client::{LsHttpClient, LsHttpClientVersion};
use localsend::http::dto::{PrepareUploadRequestDto, RegisterDto};
use localsend::http::server::common::save::FileUploadTarget;
use localsend::http::server::v2::{PrepareUploadDecisionV2, ServerEventV2};
use localsend::http::server::web::WebConfig;
use localsend::http::server::{start_with_port, ServerConfigV2, ServerHandle, TlsConfig};
use localsend::http::state::ClientInfo;
use localsend::model::discovery::ProtocolType;
use localsend::model::transfer::{FileContent, FileDto};
use localsend::receipt::{self, PeerExpectation, Role};
use std::collections::HashMap;
use tokio::sync::{mpsc, oneshot};
use tokio_util::sync::CancellationToken;

const CONTENT: &[u8] = b"hello receipt";

struct Server {
    handle: ServerHandle,
    path: std::path::PathBuf,
    _stop: oneshot::Sender<()>,
}

fn statement(role: Role, sender: &str, receiver: &str, session: &str, hash: &str) -> String {
    serde_json::json!({
        "version": 1, "role": role, "transferId": session,
        "senderId": sender, "receiverId": receiver,
        "senderName": "A", "receiverName": "B",
        "startedAt": "2026-12-31T10:00:00Z", "finishedAt": "2026-12-31T10:00:01Z",
        "acceptedBy": null, "result": "complete",
        "files": [{"id": "f", "name": "a.txt", "size": CONTENT.len(), "sha256": hash, "status": "done"}],
    })
    .to_string()
}

fn signed(statement: &str, by: &SelfSignedCert) -> String {
    let envelope = receipt::sign(statement, &by.private_key_pem, &by.certificate_pem).unwrap();
    serde_json::to_string(&envelope).unwrap()
}

async fn server(identity: &SelfSignedCert, receipts: bool) -> Server {
    let (event_tx, mut events) = mpsc::channel(8);
    let path = std::env::temp_dir().join(format!("kutuma-receipt-{}", uuid::Uuid::new_v4()));
    let (stop, stop_rx) = oneshot::channel();
    let target = path.clone();
    let reply_key = (
        identity.private_key_pem.clone(),
        identity.certificate_pem.clone(),
    );
    let own_id = identity.fingerprint.clone();
    tokio::spawn(async move {
        let mut sender_id = String::new();
        while let Some(event) = events.recv().await {
            match event {
                ServerEventV2::PrepareUpload {
                    files,
                    sender_fingerprint,
                    decision_tx,
                    ..
                } => {
                    sender_id = sender_fingerprint.unwrap_or_default();
                    let _ = decision_tx
                        .send(PrepareUploadDecisionV2::Accept(files.into_keys().collect()));
                }
                ServerEventV2::FileUpload { target_tx, .. } => {
                    let (result_tx, _) = oneshot::channel();
                    let _ = target_tx.send(FileUploadTarget::Path {
                        path: target.clone(),
                        result_tx,
                        progress_tx: None,
                    });
                }
                ServerEventV2::Receipt {
                    session_id,
                    reply_tx,
                    ..
                } => {
                    let hash = localsend::crypto::hash::sha256_hex(CONTENT);
                    let json = statement(Role::Receiver, &sender_id, &own_id, &session_id, &hash);
                    let envelope = receipt::sign(&json, &reply_key.0, &reply_key.1).unwrap();
                    let _ = reply_tx.send(serde_json::to_string(&envelope).unwrap());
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
            receipts,
            pin: None,
            verify_checksums: true,
            event_tx,
            resume_dir: None,
        }),
        WebConfig::default(),
        stop_rx,
    )
    .await
    .unwrap();
    Server {
        handle,
        path,
        _stop: stop,
    }
}

fn client(identity: &SelfSignedCert, pinned: &str) -> LsHttpClient {
    LsHttpClient::new(
        &identity.private_key_pem,
        &identity.certificate_pem,
        LsHttpClientVersion::V2,
        Some(pinned.to_string()),
        None,
    )
    .unwrap()
}

/// Sends one file; returns the session ID, the hash the client computed and
/// whether the receiver offered receipts.
async fn send(client: &LsHttpClient, sender: &SelfSignedCert, port: u16) -> (String, String, bool) {
    let file = FileDto {
        id: "f".to_string(),
        file_name: "a.txt".to_string(),
        size: CONTENT.len() as u64,
        file_type: "text/plain".to_string(),
        sha256: None,
        preview: None,
        metadata: None,
    };
    let request = PrepareUploadRequestDto {
        info: RegisterDto {
            alias: "A".to_string(),
            version: "2.2".to_string(),
            device_model: None,
            device_type: None,
            token: sender.fingerprint.clone(),
            port: 53317,
            protocol: ProtocolType::Https,
            has_web_interface: false,
        },
        files: HashMap::from([("f".to_string(), file)]),
        neusend_accounts: None,
    };
    let response = client
        .prepare_upload(
            ProtocolType::Https,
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

    let (tx, rx) = mpsc::channel(1);
    tokio::spawn(async move { tx.send(bytes::Bytes::from_static(CONTENT)).await });
    let hash = client
        .upload(
            ProtocolType::Https,
            "127.0.0.1",
            port,
            None,
            &response.session_id,
            "f",
            &response.files["f"],
            FileContent::Stream(rx),
            |_| {},
            CancellationToken::new(),
        )
        .await
        .unwrap();
    (
        response.session_id,
        hash,
        response.neusend_receipt.is_some(),
    )
}

async fn post(client: &LsHttpClient, port: u16, session: &str, body: String) -> Option<String> {
    client
        .post_receipt(ProtocolType::Https, "127.0.0.1", port, session, body)
        .await
        .ok()
}

#[tokio::test]
async fn exchanges_statements_once_and_only_with_the_sender() {
    let sender = generate_self_signed().unwrap();
    let receiver = generate_self_signed().unwrap();
    let intruder = generate_self_signed().unwrap();
    let server = server(&receiver, true).await;
    let port = server.handle.port();
    let client_a = client(&sender, &receiver.fingerprint);

    let (session, hash, offered) = send(&client_a, &sender, port).await;
    assert!(offered);
    assert_eq!(hash, localsend::crypto::hash::sha256_hex(CONTENT));

    let own = signed(
        &statement(
            Role::Sender,
            &sender.fingerprint,
            &receiver.fingerprint,
            &session,
            &hash,
        ),
        &sender,
    );
    // Another device, even with a validly signed statement of its own.
    let other = signed(
        &statement(
            Role::Sender,
            &intruder.fingerprint,
            &receiver.fingerprint,
            &session,
            &hash,
        ),
        &intruder,
    );
    let client_c = client(&intruder, &receiver.fingerprint);
    assert!(post(&client_c, port, &session, other).await.is_none());

    let answer = post(&client_a, port, &session, own.clone())
        .await
        .expect("answer");
    receipt::accept_peer(
        &answer,
        &PeerExpectation {
            peer_id: &receiver.fingerprint,
            own_id: &sender.fingerprint,
            peer_role: Role::Receiver,
            transfer_id: &session,
        },
    )
    .unwrap();

    // Only once.
    assert!(post(&client_a, port, &session, own).await.is_none());

    let _ = std::fs::remove_file(&server.path);
}

#[tokio::test]
async fn a_receiver_without_receipt_support_does_not_offer_them() {
    let sender = generate_self_signed().unwrap();
    let receiver = generate_self_signed().unwrap();
    let server = server(&receiver, false).await;
    let client = client(&sender, &receiver.fingerprint);

    let (_, _, offered) = send(&client, &sender, server.handle.port()).await;
    assert!(!offered);

    let _ = std::fs::remove_file(&server.path);
}

#[tokio::test]
async fn the_account_is_only_told_to_a_sender_that_can_use_it() {
    let sender = generate_self_signed().unwrap();
    let receiver = generate_self_signed().unwrap();

    // (the sender understands accounts, the receiver's setting, capability answered, account answered)
    for (understands, setting, capability, told) in [
        (true, Some("PC\\jsmith"), Some(1), Some("PC\\jsmith")),
        (true, None, Some(1), None),
        (false, Some("PC\\jsmith"), None, None),
    ] {
        let server = server(&receiver, true).await;
        server.handle.set_receipt_account(setting.map(String::from));
        let request = PrepareUploadRequestDto {
            info: RegisterDto {
                alias: "A".to_string(),
                version: "2.2".to_string(),
                device_model: None,
                device_type: None,
                token: sender.fingerprint.clone(),
                port: 53317,
                protocol: ProtocolType::Https,
                has_web_interface: false,
            },
            files: HashMap::from([(
                "f".to_string(),
                FileDto {
                    id: "f".to_string(),
                    file_name: "a.txt".to_string(),
                    size: 1,
                    file_type: "text/plain".to_string(),
                    sha256: None,
                    preview: None,
                    metadata: None,
                },
            )]),
            neusend_accounts: understands.then_some(1),
        };
        let response = client(&sender, &receiver.fingerprint)
            .prepare_upload(
                ProtocolType::Https,
                "127.0.0.1",
                server.handle.port(),
                None,
                request,
                None,
                CancellationToken::new(),
            )
            .await
            .unwrap()
            .response
            .unwrap();
        assert_eq!(response.neusend_accounts, capability);
        assert_eq!(response.neusend_account.as_deref(), told);
    }
}
