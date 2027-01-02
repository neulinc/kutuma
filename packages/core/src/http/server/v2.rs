use crate::http::dto_v2::{
    InfoResponseDtoV2, PrepareUploadRequestDtoV2, PrepareUploadResponseDtoV2, RegisterDtoV2,
    RegisterResponseDtoV2, ResumeFileStateDto, ResumeRequestDto, ResumeResponseDto,
};
use crate::http::server::common::collect_to_json::{
    CollectToJson, PREPARE_UPLOAD_BODY_LIMIT, SMALL_JSON_BODY_LIMIT,
};
use crate::http::server::common::error::AppError;
use crate::http::server::common::pin::check_pin;
use crate::http::server::common::query::parse_query;
use crate::http::server::common::response::{empty_body, full_body, BoxedBody, JsonResponse};
use crate::http::server::common::resume;
use crate::http::server::common::save::{
    save_req_to_part, FileTimestamps, FileUploadTarget, SaveResult, UploadedPart,
};
use crate::http::server::common::session::{
    FileStatusV2, PendingSessionV2, SessionFileV2, SessionResume, SessionStateV2, UploadSessionV2,
};
use crate::http::server::PeerIp;
use crate::http::server::{common, AppState, RequestClientInfo, V2State};
use crate::model::discovery::PROTOCOL_VERSION_V2;
use crate::model::transfer::FileDto;
use crate::util::filename;
use http_body_util::{BodyExt, Limited};
use hyper::body::Incoming;
use hyper::{Request, Response, StatusCode};
use std::collections::{HashMap, HashSet};
use std::sync::Arc;
use tokio::sync::oneshot;
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

/// Events emitted by the v2 HTTP server that must be handled by the application.
#[derive(Debug)]
pub enum ServerEventV2 {
    /// A device registered itself via `POST /api/localsend/v2/register`.
    ///
    /// On TLS, this event is only emitted when `info.fingerprint` matches the
    /// SHA-256 fingerprint of the client certificate verified during the mTLS
    /// handshake, so the fingerprint cannot be spoofed. Clients without a
    /// certificate are ignored.
    Register {
        /// The IP address of the remote device.
        ip: PeerIp,

        /// The device information sent by the remote device.
        info: RegisterDtoV2,
    },

    /// Kutuma: the sender of a session posted its signed receipt statement.
    /// It is already checked: signed by the certificate that opened the
    /// session, and about this session and these two devices.
    ///
    /// The application answers with its own signed statement on `reply_tx`;
    /// dropping it answers with an error.
    Receipt {
        session_id: String,
        envelope: String,
        reply_tx: oneshot::Sender<String>,
    },

    /// Kutuma: the sender of an unfinished transfer asks to continue it. Its certificate was already checked, so the
    /// application answers without asking the user: [PrepareUploadDecisionV2::Accept] with the unfinished files.
    Resume {
        session_id: String,
        ip: PeerIp,
        /// The session ID of the first session of the transfer.
        transfer_id: String,
        peer_id: String,
        peer_alias: String,
        files: Vec<ResumeFileV2>,
        decision_tx: oneshot::Sender<PrepareUploadDecisionV2>,
    },

    /// A sender requests to upload files via `POST /api/localsend/v2/prepare-upload`.
    ///
    /// The application must answer on `decision_tx`.
    /// Dropping `decision_tx` results in a 500 response.
    PrepareUpload {
        /// The session ID the upload session will have when the request is
        /// accepted. Pre-generated so the application can track the session
        /// consistently from the start.
        session_id: String,

        /// The IP address of the sender.
        ip: PeerIp,

        /// The device information of the sender.
        ///
        /// On TLS with a client certificate, `info.fingerprint` matches
        /// `sender_fingerprint` (up to case): the request is rejected
        /// otherwise. Without one, `info` is self-reported.
        info: RegisterDtoV2,

        /// The fingerprint identifying the sender. Use this instead of
        /// `info.fingerprint`, which is self-reported.
        ///
        /// On TLS, the SHA-256 fingerprint (uppercase hex) of the sender's
        /// client certificate verified during the mTLS handshake, so it cannot
        /// be spoofed. Without TLS, the self-reported `info.fingerprint`.
        ///
        /// `None` when the sender presented no client certificate on TLS (e.g. a
        /// browser while the web pages are served): the sender is anonymous and
        /// must not be treated as a known device.
        sender_fingerprint: Option<String>,

        /// The offered files, mapped by file ID.
        files: HashMap<String, FileDto>,

        /// Channel to send the decision (accept all, a subset, or decline).
        decision_tx: oneshot::Sender<PrepareUploadDecisionV2>,
        /// Kutuma: if accepted, the files must be saved as [FileUploadTarget::Resumable].
        resumable: bool,
    },

    /// An accepted file is being uploaded via `POST /api/localsend/v2/upload`.
    ///
    /// The application must answer on `target_tx` with where the file content
    /// should go (a stream to consume itself, a path, or a file descriptor).
    /// Dropping `target_tx` results in a 500 response.
    FileUpload {
        /// The session ID of the upload session.
        session_id: String,

        /// The ID of the file being uploaded.
        file_id: String,

        /// The metadata of the file being uploaded.
        file: FileDto,

        /// Channel to send the target the file content should be written to.
        target_tx: oneshot::Sender<FileUploadTarget>,
    },

    /// An upload session ended.
    SessionEnd {
        /// The session ID of the ended session.
        session_id: String,

        /// Why the session ended.
        reason: SessionEndReasonV2,
    },

    /// A prepare-upload request was aborted before a session was created,
    /// e.g. the sender disconnected while the application was still deciding.
    /// The `decision_tx` of the [ServerEventV2::PrepareUpload] with the same
    /// session ID is dead; answering it has no effect.
    PrepareUploadAborted {
        /// The session ID of the aborted prepare-upload request.
        session_id: String,
    },

    /// `POST /api/localsend/v2/cancel` was received for a session this server
    /// does not manage. This happens when the remote device cancels a transfer
    /// that this application is currently *sending* to it: the session ID is
    /// the one issued by the remote device during prepare-upload.
    ///
    /// The application must verify that `ip` matches the target of the
    /// send session before cancelling it.
    CancelReceived {
        /// The IP address of the remote device requesting the cancellation.
        ip: PeerIp,

        /// The session ID as known by the remote device.
        session_id: String,
    },

    /// The listening socket failed permanently, e.g. because the OS
    /// invalidated it while the application was suspended (iOS reclaims the
    /// sockets of suspended apps). The server has stopped itself; the
    /// application must restart it to become reachable again.
    ListenerFailed {
        /// Description of the failure.
        error: String,
    },
}

/// A file of a transfer being resumed.
#[derive(Debug, Clone)]
pub struct ResumeFileV2 {
    pub dto: FileDto,
    /// Complete, saved at [path](Self::path) with the hash [sha256](Self::sha256).
    pub done: bool,
    pub path: Option<std::path::PathBuf>,
    pub sha256: Option<String>,
    pub offset: u64,
    pub restart_reason: Option<String>,
    /// Set if the source changed since it was accepted: the size accepted then. The file is only received again if
    /// the decision names it; leaving it out discards its partial.
    pub old_size: Option<u64>,
    /// Changed and not accepted in an earlier session.
    pub declined: bool,
}

/// The application's decision for a prepare-upload request.
#[derive(Debug)]
pub enum PrepareUploadDecisionV2 {
    /// Accept the given file IDs (a subset of the offered files).
    /// An empty set responds with 204 (no file transfer needed).
    Accept(HashSet<String>),

    /// Decline the request (403).
    Decline,
}

/// Why an upload session ended.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum SessionEndReasonV2 {
    /// All accepted files reached a final state (finished or failed).
    Finished,

    /// The sender cancelled the session via `POST /api/localsend/v2/cancel`.
    Cancelled,
}

pub(crate) async fn register(
    body: Incoming,
    state: AppState,
    client_info: RequestClientInfo,
) -> Result<JsonResponse<RegisterResponseDtoV2>, AppError> {
    let payload = body
        .collect_to_json::<RegisterDtoV2>(SMALL_JSON_BODY_LIMIT)
        .await?;

    // On TLS, only trust registrations whose claimed fingerprint is proven
    // by the client certificate of the mTLS handshake.
    let fingerprint_valid = match client_info.sender_fingerprint(&payload.fingerprint) {
        Some(fingerprint) => payload.fingerprint.eq_ignore_ascii_case(&fingerprint),
        None => false,
    };

    if let Some(v2) = &state.v2 {
        if fingerprint_valid {
            // Not awaited: registrations arrive in bursts (every device on the
            // network answers an announcement, and a peer scanning its subnet
            // registers with everyone), so the channel fills up easily. Waiting
            // would block this request handler — and every later one — until
            // the application catches up, which is what makes the device stop
            // answering `register` altogether.
            //
            // The event carries no responder, and peers repeat their
            // announcement, so a dropped registration is recoverable.
            if let Err(err) = v2.event_tx.try_send(ServerEventV2::Register {
                ip: client_info.ip,
                info: payload,
            }) {
                tracing::debug!("Dropped a register event: {err}");
            }
        } else {
            tracing::warn!(
                "Ignoring register from {}: claimed fingerprint is not proven by a client certificate",
                client_info.ip
            );
        }
    }

    let info = state.info.lock().await.clone();
    let download = state.web.share.download().is_some();

    Ok(JsonResponse {
        status: StatusCode::OK,
        body: RegisterResponseDtoV2 {
            alias: info.alias,
            version: PROTOCOL_VERSION_V2.to_string(),
            device_model: info.device_model,
            device_type: info.device_type,
            fingerprint: info.token,
            download,
        },
    })
}

pub(crate) async fn info(state: AppState) -> Result<JsonResponse<InfoResponseDtoV2>, AppError> {
    let info = state.info.lock().await.clone();
    let download = state.web.share.download().is_some();

    Ok(JsonResponse {
        status: StatusCode::OK,
        body: InfoResponseDtoV2 {
            alias: info.alias,
            version: PROTOCOL_VERSION_V2.to_string(),
            device_model: info.device_model,
            device_type: info.device_type,
            fingerprint: info.token,
            download,
        },
    })
}

pub(crate) async fn prepare_upload(
    req: Request<Incoming>,
    state: AppState,
    client_info: RequestClientInfo,
) -> Result<Response<BoxedBody>, AppError> {
    let v2 = require_v2(&state)?;
    let query = parse_query(req.uri().query());

    check_pin(
        v2.pin.as_deref(),
        &v2.pin_attempts,
        &query,
        client_info.ip.ip,
    )
    .await?;

    let mut payload = req
        .into_body()
        .collect_to_json::<PrepareUploadRequestDtoV2>(PREPARE_UPLOAD_BODY_LIMIT)
        .await?;

    if payload.files.is_empty() {
        return Err(AppError::BadRequest("No files provided".to_string()));
    }

    // Senders on macOS send NFD names (e.g. Korean as separate jamo). Normalize
    // once here so every consumer (UI, history, save path) sees NFC.
    for file in payload.files.values_mut() {
        file.file_name = filename::normalize(&file.file_name);
    }

    // Like `register`: a sender with a client certificate must claim the
    // fingerprint of that certificate, so that `info` cannot pass itself off
    // as another device. Plain HTTP and anonymous senders have nothing to
    // check the claim against.
    let sender_fingerprint = client_info.sender_fingerprint(&payload.info.fingerprint);
    if sender_fingerprint
        .as_deref()
        .is_some_and(|fingerprint| !payload.info.fingerprint.eq_ignore_ascii_case(fingerprint))
    {
        return Err(AppError::Message(
            StatusCode::FORBIDDEN,
            "Fingerprint does not match the client certificate".to_string(),
        ));
    }

    let session_id = Uuid::new_v4().to_string();
    let cancelled = CancellationToken::new();

    // Claim the single session slot.
    {
        let mut slot = v2.session.lock().await;
        if slot.is_some() {
            return Err(AppError::Message(
                StatusCode::CONFLICT,
                "Blocked by another session".to_string(),
            ));
        }
        *slot = Some(SessionStateV2::Pending(PendingSessionV2 {
            session_id: session_id.clone(),
            sender_ip: client_info.ip,
            cancel: cancelled.clone(),
        }));
    }

    // Frees the slot again if this request is aborted before a session is created.
    let mut pending_guard = PendingSessionGuard::new(v2.clone(), session_id.clone());

    let resume_alias = payload.info.alias.clone();
    let understands_accounts = payload.neusend_accounts == Some(1);
    // Kutuma: resuming needs a sender that proved its identity, now and later.
    let resume_peer = client_info
        .certificate_fingerprint()
        .filter(|_| v2.resume_dir.is_some() && payload.neusend_resume == Some(1));
    let (decision_tx, decision_rx) = oneshot::channel();
    let event = ServerEventV2::PrepareUpload {
        session_id: session_id.clone(),
        ip: client_info.ip,
        info: payload.info,
        sender_fingerprint,
        files: payload.files.clone(),
        decision_tx,
        resumable: resume_peer.is_some(),
    };
    if v2.event_tx.send(event).await.is_err() {
        return Err(AppError::Status(StatusCode::INTERNAL_SERVER_ERROR));
    }

    // The sender may cancel the request while the application is deciding.
    // Returning with the guard still armed frees the slot and emits
    // [ServerEventV2::PrepareUploadAborted], like a dropped connection.
    let decision = tokio::select! {
        decision = decision_rx => {
            decision.map_err(|_| AppError::Status(StatusCode::INTERNAL_SERVER_ERROR))?
        }
        _ = cancelled.cancelled() => {
            return Err(AppError::Message(
                StatusCode::FORBIDDEN,
                "Cancelled by sender".to_string(),
            ));
        }
    };

    let accepted_ids = match decision {
        PrepareUploadDecisionV2::Decline => {
            pending_guard.clear().await;
            return Err(AppError::Message(
                StatusCode::FORBIDDEN,
                "Rejected".to_string(),
            ));
        }
        PrepareUploadDecisionV2::Accept(ids) => ids,
    };

    let peer_alias = resume_alias;

    let files: HashMap<String, SessionFileV2> = payload
        .files
        .into_iter()
        .filter(|(id, _)| accepted_ids.contains(id))
        .map(|(id, dto)| {
            let file = SessionFileV2 {
                dto,
                token: Uuid::new_v4().to_string(),
                status: FileStatusV2::Pending,
                attempts: 0,
                offset: 0,
                uploaded: None,
            };
            (id, file)
        })
        .collect();

    if files.is_empty() {
        // Nothing to transfer.
        pending_guard.clear().await;
        let mut res = Response::new(empty_body());
        *res.status_mut() = StatusCode::NO_CONTENT;
        return Ok(res);
    }

    let tokens: HashMap<String, String> = files
        .iter()
        .map(|(id, file)| (id.clone(), file.token.clone()))
        .collect();

    // A receipt is only exchanged with a sender that proved its identity.
    let receipt_sender = client_info
        .certificate_fingerprint()
        .filter(|_| v2.offers_receipts);
    if let Some(fingerprint) = &receipt_sender {
        v2.receipts.lock().await.open(
            session_id.clone(),
            fingerprint.clone(),
            session_id.clone(),
        );
    }

    let resume = resume_peer.and_then(|peer_id| {
        let dir = v2.resume_dir.as_ref()?;
        let record = resume::IncomingTransfer {
            transfer_id: session_id.clone(),
            peer_id: peer_id.clone(),
            peer_alias,
            updated_at: resume::now(),
            files: files
                .iter()
                .map(|(id, file)| {
                    let entry = resume::IncomingFile {
                        name: file.dto.file_name.clone(),
                        size: file.dto.size,
                        dto: serde_json::to_string(&file.dto).unwrap_or_default(),
                        ..Default::default()
                    };
                    (id.clone(), entry)
                })
                .collect(),
        };
        resume::remove_expired(dir, resume::now());
        match resume::save(dir, &record) {
            Ok(()) => Some(SessionResume {
                transfer_id: session_id.clone(),
                peer_id,
                cancel: CancellationToken::new(),
            }),
            Err(e) => {
                tracing::warn!("Resume is not available, its record cannot be written: {e}");
                None
            }
        }
    });
    let resumable = resume.is_some();

    {
        let mut slot = v2.session.lock().await;
        *slot = Some(SessionStateV2::Active(UploadSessionV2 {
            session_id: session_id.clone(),
            sender_ip: client_info.ip,
            files,
            resume,
        }));
    }
    pending_guard.disarm();

    tracing::info!("Upload session created: {session_id}");

    // Kutuma: told only to a sender that proved its identity and can use it.
    let accounts = receipt_sender.is_some() && understands_accounts;

    Ok(JsonResponse {
        status: StatusCode::OK,
        body: PrepareUploadResponseDtoV2 {
            session_id,
            files: tokens,
            neusend_receipt: receipt_sender.map(|_| 1),
            neusend_resume: resumable.then_some(1),
            neusend_accounts: accounts.then_some(1),
            neusend_account: accounts.then(|| receipt_account(&v2)).flatten(),
        },
    }
    .into_response())
}

fn receipt_account(v2: &V2State) -> Option<String> {
    v2.receipt_account.lock().expect("not poisoned").clone()
}

pub(crate) async fn upload(
    req: Request<Incoming>,
    state: AppState,
    client_info: RequestClientInfo,
) -> Result<Response<BoxedBody>, AppError> {
    let v2 = require_v2(&state)?;
    let query = parse_query(req.uri().query());

    let (Some(session_id), Some(file_id), Some(token)) = (
        query.get("sessionId"),
        query.get("fileId"),
        query.get("token"),
    ) else {
        return Err(AppError::Message(
            StatusCode::BAD_REQUEST,
            "Missing parameters".to_string(),
        ));
    };

    // Validate the request and mark the file as in progress.
    let offset: u64 = match query.get("offset") {
        Some(offset) => offset
            .parse()
            .map_err(|_| AppError::BadRequest("Invalid offset".to_string()))?,
        None => 0,
    };
    let (file_dto, resume) = {
        let mut slot = v2.session.lock().await;
        let Some(SessionStateV2::Active(session)) = slot.as_mut() else {
            return Err(invalid_token_error());
        };
        if session.session_id != *session_id || session.sender_ip != client_info.ip {
            return Err(invalid_token_error());
        }
        let Some(file) = session.files.get_mut(file_id) else {
            return Err(invalid_token_error());
        };
        if file.token != *token || file.status != FileStatusV2::Pending {
            return Err(invalid_token_error());
        }
        // The sender may start a resumed file over, never skip ahead.
        if offset != 0 && offset != file.offset {
            return Err(AppError::Message(
                StatusCode::CONFLICT,
                "Unexpected offset".to_string(),
            ));
        }
        file.status = FileStatusV2::InProgress;
        file.attempts = file.attempts.saturating_add(1);
        let dto = file.dto.clone();
        let resume = session
            .resume
            .as_ref()
            .map(|r| (r.transfer_id.clone(), r.cancel.clone()));
        (dto, resume)
    };

    // Marks the file as failed if this request is aborted mid-transfer.
    let mut upload_guard = UploadGuard::new(v2.clone(), session_id.clone(), file_id.clone());

    let file_size = file_dto.size;
    let expected_sha256 = match v2.verify_checksums {
        true => file_dto.sha256.clone(),
        false => None,
    };
    let timestamps = FileTimestamps::of(&file_dto);
    let (target_tx, target_rx) = oneshot::channel::<FileUploadTarget>();

    let event = ServerEventV2::FileUpload {
        session_id: session_id.clone(),
        file_id: file_id.clone(),
        file: file_dto,
        target_tx,
    };
    if v2.event_tx.send(event).await.is_err() {
        upload_guard.finish(SaveResult::Failed).await;
        return Err(AppError::Status(StatusCode::INTERNAL_SERVER_ERROR));
    }

    let Ok(target) = target_rx.await else {
        upload_guard.finish(SaveResult::Failed).await;
        return Err(AppError::Status(StatusCode::INTERNAL_SERVER_ERROR));
    };

    if let FileUploadTarget::Resumable {
        path,
        result_tx,
        progress_tx,
    } = target
    {
        let (Some((transfer_id, cancel)), Some(dir)) = (resume, v2.resume_dir.clone()) else {
            let _ = result_tx.send(Err("Not a resumable session".to_string()));
            upload_guard.finish(SaveResult::Failed).await;
            return Err(AppError::Status(StatusCode::INTERNAL_SERVER_ERROR));
        };
        let result = tokio::select! {
            result = receive_part(req, &dir, &transfer_id, file_id, path, offset, file_size, progress_tx) => result,
            _ = cancel.cancelled() => Err("Replaced by a resumed transfer".to_string()),
        };
        v2.receipts.lock().await.touch(session_id);
        return match result {
            Ok(()) => {
                let mut slot = v2.session.lock().await;
                if let Some(SessionStateV2::Active(session)) = slot.as_mut() {
                    if session.session_id == *session_id {
                        if let Some(file) = session.files.get_mut(file_id) {
                            file.status = FileStatusV2::Uploaded;
                            file.uploaded = Some(UploadedPart { result_tx });
                        }
                    }
                }
                upload_guard.armed = false;
                Ok(Response::new(empty_body()))
            }
            Err(error) => {
                tracing::warn!("Upload of a resumable file failed: {error}");
                let _ = result_tx.send(Err(error));
                upload_guard.finish(SaveResult::Failed).await;
                Err(AppError::Status(StatusCode::INTERNAL_SERVER_ERROR))
            }
        };
    }

    if offset != 0 {
        upload_guard.finish(SaveResult::Failed).await;
        return Err(AppError::Status(StatusCode::CONFLICT));
    }

    let result = common::save::save_req_to_target(
        req,
        target,
        file_size,
        expected_sha256.as_deref(),
        timestamps,
    )
    .await;

    upload_guard.finish(result).await;
    v2.receipts.lock().await.touch(session_id);

    match result {
        SaveResult::Success => Ok(Response::new(empty_body())),
        SaveResult::Failed => Err(AppError::Status(StatusCode::INTERNAL_SERVER_ERROR)),
        SaveResult::HashMismatch => Err(AppError::Message(
            StatusCode::UNPROCESSABLE_ENTITY,
            "Checksum mismatch".to_string(),
        )),
    }
}

/// Kutuma: `POST /api/neusend/v1/receipt?sessionId=...`
pub(crate) async fn receipt(
    req: Request<Incoming>,
    state: AppState,
    client_info: RequestClientInfo,
) -> Result<Response<BoxedBody>, AppError> {
    let v2 = require_v2(&state)?;
    let forbidden = || AppError::Status(StatusCode::FORBIDDEN);
    let query = parse_query(req.uri().query());
    let session_id = query.get("sessionId").ok_or_else(forbidden)?.clone();
    let peer_id = client_info
        .certificate_fingerprint()
        .ok_or_else(forbidden)?;
    let Some(transfer_id) = v2.receipts.lock().await.take(&session_id, &peer_id) else {
        return Err(forbidden());
    };

    let body = Limited::new(req.into_body(), crate::receipt::MAX_ENVELOPE_BYTES)
        .collect()
        .await
        .map_err(|_| AppError::Status(StatusCode::PAYLOAD_TOO_LARGE))?
        .to_bytes();
    let body =
        String::from_utf8(body.to_vec()).map_err(|_| AppError::Status(StatusCode::BAD_REQUEST))?;

    let own_id = state.info.lock().await.token.clone();
    crate::receipt::accept_peer(
        &body,
        &crate::receipt::PeerExpectation {
            peer_id: &peer_id,
            own_id: &own_id,
            peer_role: crate::receipt::Role::Sender,
            transfer_id: &transfer_id,
        },
    )
    .map_err(|e| {
        tracing::warn!("Rejected a receipt statement: {e}");
        forbidden()
    })?;

    let (reply_tx, reply_rx) = oneshot::channel();
    let event = ServerEventV2::Receipt {
        session_id,
        envelope: body,
        reply_tx,
    };
    let unavailable = || AppError::Status(StatusCode::SERVICE_UNAVAILABLE);
    v2.event_tx.send(event).await.map_err(|_| unavailable())?;
    let reply = tokio::time::timeout(std::time::Duration::from_secs(60), reply_rx)
        .await
        .map_err(|_| unavailable())?
        .map_err(|_| unavailable())?;

    let mut res = Response::new(full_body(reply));
    res.headers_mut().insert(
        hyper::header::CONTENT_TYPE,
        hyper::header::HeaderValue::from_static("application/json"),
    );
    Ok(res)
}

/// Writes the body of a resumable upload to the partial file of its record.
#[allow(clippy::too_many_arguments)]
async fn receive_part(
    req: Request<Incoming>,
    dir: &std::path::Path,
    transfer_id: &str,
    file_id: &str,
    path: std::path::PathBuf,
    offset: u64,
    size: u64,
    progress_tx: Option<tokio::sync::mpsc::Sender<u64>>,
) -> Result<(), String> {
    let gone = || "The transfer was discarded".to_string();
    let mut record = resume::load(dir, transfer_id).ok_or_else(gone)?;
    let entry = record.files.get_mut(file_id).ok_or_else(gone)?;
    // A resumed file keeps the name and partial it started with.
    let part = match &entry.part {
        Some(part) if part.is_file() => part.clone(),
        _ if offset > 0 => return Err("The partial file is gone".to_string()),
        _ => {
            let target = entry.path.clone().unwrap_or(path);
            let part = resume::create_part(&target)
                .map_err(|e| format!("Failed to create the partial file: {e}"))?;
            entry.path = Some(target);
            entry.part = Some(part.clone());
            part
        }
    };
    entry.offset = offset;
    entry.prefix_sha256 = None;
    if offset > 0 {
        let prefix = resume::hash_prefix(&part, offset).map_err(|e| e.to_string())?;
        entry.prefix_sha256 = Some(resume::hex_of(&prefix));
    }
    record.updated_at = resume::now();
    resume::save(dir, &record).map_err(|e| format!("Failed to write the resume record: {e}"))?;

    save_req_to_part(req, &part, offset, size, progress_tx, |saved, hash| {
        if let Some(entry) = record.files.get_mut(file_id) {
            entry.offset = saved;
            entry.prefix_sha256 = Some(hash);
        }
        record.updated_at = resume::now();
        if resume::load(dir, transfer_id).is_some() {
            if let Err(e) = resume::save(dir, &record) {
                tracing::warn!("Failed to write the resume record: {e}");
            }
        }
    })
    .await
}

/// Kutuma: `POST /api/neusend/v1/finish?sessionId&fileId&token&sha256`
pub(crate) async fn finish(
    req: Request<Incoming>,
    state: AppState,
    client_info: RequestClientInfo,
) -> Result<Response<BoxedBody>, AppError> {
    let v2 = require_v2(&state)?;
    let query = parse_query(req.uri().query());
    let (Some(session_id), Some(file_id), Some(token), Some(sha256)) = (
        query.get("sessionId"),
        query.get("fileId"),
        query.get("token"),
        query.get("sha256"),
    ) else {
        return Err(AppError::BadRequest("Missing parameters".to_string()));
    };
    let dir = v2.resume_dir.clone().ok_or_else(invalid_token_error)?;

    let (uploaded, transfer_id, dto) = {
        let mut slot = v2.session.lock().await;
        let Some(SessionStateV2::Active(session)) = slot.as_mut() else {
            return Err(invalid_token_error());
        };
        let peer = client_info.certificate_fingerprint();
        let Some(resume) = session.resume.as_ref() else {
            return Err(invalid_token_error());
        };
        if session.session_id != *session_id || peer.as_ref() != Some(&resume.peer_id) {
            return Err(invalid_token_error());
        }
        let transfer_id = resume.transfer_id.clone();
        let Some(file) = session.files.get_mut(file_id) else {
            return Err(invalid_token_error());
        };
        if file.token != *token {
            return Err(invalid_token_error());
        }
        let Some(uploaded) = file.uploaded.take() else {
            return Err(invalid_token_error());
        };
        (uploaded, transfer_id, file.dto.clone())
    };

    let expected = sha256.to_lowercase();
    let file = file_id.clone();
    let checked = tokio::task::spawn_blocking(move || {
        check_and_name(&dir, &transfer_id, &file, &expected, &dto)
    })
    .await
    .unwrap_or_else(|e| Err((SaveResult::Failed, e.to_string())));

    let (result, answer) = match checked {
        Ok(saved) => (SaveResult::Success, Ok(saved)),
        Err((result, error)) => (result, Err(error)),
    };
    let _ = uploaded.result_tx.send(answer);
    if result == SaveResult::HashMismatch {
        let mut slot = v2.session.lock().await;
        if let Some(SessionStateV2::Active(session)) = slot.as_mut() {
            if let Some(file) = session.files.get_mut(file_id) {
                file.offset = 0;
            }
        }
    }
    finalize_file(&v2, session_id, file_id, result).await;
    v2.receipts.lock().await.touch(session_id);

    match result {
        SaveResult::Success => Ok(Response::new(empty_body())),
        SaveResult::Failed => Err(AppError::Status(StatusCode::INTERNAL_SERVER_ERROR)),
        SaveResult::HashMismatch => Err(AppError::Message(
            StatusCode::UNPROCESSABLE_ENTITY,
            "Checksum mismatch".to_string(),
        )),
    }
}

/// Reads the partial back and, if it is the whole source, gives it its real name.
fn check_and_name(
    dir: &std::path::Path,
    transfer_id: &str,
    file_id: &str,
    expected_sha256: &str,
    dto: &FileDto,
) -> Result<(std::path::PathBuf, String), (SaveResult, String)> {
    let failed = |error: String| (SaveResult::Failed, error);
    let gone = || failed("The transfer was discarded".to_string());
    let mut record = resume::load(dir, transfer_id).ok_or_else(gone)?;
    let entry = record.files.get_mut(file_id).ok_or_else(gone)?;
    let (Some(part), Some(path)) = (entry.part.clone(), entry.path.clone()) else {
        return Err(gone());
    };

    let length = std::fs::metadata(&part)
        .map_err(|e| failed(e.to_string()))?
        .len();
    let actual = resume::hash_prefix(&part, length).map_err(|e| failed(e.to_string()))?;
    let actual = resume::hex_of(&actual);
    if length != entry.size || actual != expected_sha256 {
        // Nothing of it can be trusted: the next attempt starts over.
        let _ = std::fs::File::create(&part);
        entry.offset = 0;
        entry.prefix_sha256 = None;
        let _ = resume::save(dir, &record);
        return Err((SaveResult::HashMismatch, "Checksum mismatch".to_string()));
    }

    let timestamps = FileTimestamps::of(dto);
    timestamps.apply(&part);
    let saved =
        resume::move_into_place(&part, &path).map_err(|e| failed(format!("Failed to save: {e}")))?;
    entry.done = true;
    entry.path = Some(saved.clone());
    entry.part = None;
    entry.sha256 = Some(actual.clone());
    record.updated_at = resume::now();
    if let Err(e) = resume::save(dir, &record) {
        tracing::warn!("Failed to write the resume record: {e}");
    }
    Ok((saved, actual))
}

/// Kutuma: records what the application decided about files whose source changed. The partial of each is deleted: an
/// accepted file starts over, a declined one leaves the transfer. `None` if the transfer was discarded meanwhile.
fn apply_decision(
    dir: &std::path::Path,
    transfer_id: &str,
    changed: Vec<(FileDto, bool)>,
) -> Option<resume::IncomingTransfer> {
    let mut record = resume::load(dir, transfer_id)?;
    for (dto, accepted) in changed {
        let Some(entry) = record.files.get_mut(&dto.id) else {
            continue;
        };
        if let Some(part) = entry.part.take() {
            // Only ever delete files that carry the partial extension.
            if part.extension().is_some_and(|e| e == resume::PART_EXTENSION) {
                let _ = std::fs::remove_file(part);
            }
        }
        entry.offset = 0;
        entry.prefix_sha256 = None;
        entry.size = dto.size;
        entry.dto = serde_json::to_string(&dto).ok()?;
        entry.declined = !accepted;
    }
    record.updated_at = resume::now();
    if let Err(e) = resume::save(dir, &record) {
        tracing::warn!("Failed to write the resume record: {e}");
        return None;
    }
    Some(record)
}

/// Kutuma: `POST /api/neusend/v1/resume`
pub(crate) async fn resume(
    req: Request<Incoming>,
    state: AppState,
    client_info: RequestClientInfo,
) -> Result<JsonResponse<ResumeResponseDto>, AppError> {
    let v2 = require_v2(&state)?;
    let forbidden = || {
        AppError::Message(
            StatusCode::FORBIDDEN,
            "There is nothing to resume".to_string(),
        )
    };
    let dir = v2.resume_dir.clone().ok_or_else(forbidden)?;
    let peer_id = client_info
        .certificate_fingerprint()
        .ok_or_else(forbidden)?;
    let request = req
        .into_body()
        .collect_to_json::<ResumeRequestDto>(PREPARE_UPLOAD_BODY_LIMIT)
        .await?;
    let understands_accounts = request.neusend_accounts == Some(1);

    let record = resume::load(&dir, &request.transfer_id).ok_or_else(forbidden)?;
    if record.peer_id != peer_id {
        return Err(forbidden());
    }

    let session_id = Uuid::new_v4().to_string();
    let cancelled = CancellationToken::new();
    let replaced = {
        let mut slot = v2.session.lock().await;
        let replaced = match slot.as_ref() {
            None => None,
            // The broken session of this very transfer may still be around.
            Some(SessionStateV2::Active(session))
                if session.resume.as_ref().is_some_and(|r| {
                    r.transfer_id == request.transfer_id && r.peer_id == peer_id
                }) =>
            {
                if let Some(resume) = &session.resume {
                    resume.cancel.cancel();
                }
                Some(session.session_id.clone())
            }
            Some(_) => {
                return Err(AppError::Message(
                    StatusCode::CONFLICT,
                    "Blocked by another session".to_string(),
                ));
            }
        };
        *slot = Some(SessionStateV2::Pending(PendingSessionV2 {
            session_id: session_id.clone(),
            sender_ip: client_info.ip,
            cancel: cancelled.clone(),
        }));
        replaced
    };
    let mut pending_guard = PendingSessionGuard::new(v2.clone(), session_id.clone());
    if let Some(replaced) = replaced {
        let _ = v2
            .event_tx
            .send(ServerEventV2::SessionEnd {
                session_id: replaced,
                reason: SessionEndReasonV2::Cancelled,
            })
            .await;
    }

    // Reading the partials can take a while for large files.
    let (record, files) = {
        let dir = dir.clone();
        let mut record = record;
        let requested = request.files.clone();
        tokio::task::spawn_blocking(move || {
            let mut files = Vec::new();
            // Every file of the transfer, so that the application and its receipt do not lose the ones the sender
            // can no longer offer.
            for (id, entry) in record.files.iter_mut() {
                let Ok(mut dto) = serde_json::from_str::<FileDto>(&entry.dto) else {
                    continue;
                };
                let mut offset = entry.offset;
                let mut old_size = None;
                let reason = match requested.iter().find(|r| r.id == *id) {
                    _ if entry.done || entry.declined => None,
                    // The record keeps what was accepted until the application accepts the new version.
                    Some(requested) if requested.changed || requested.size != entry.size => {
                        old_size = Some(entry.size);
                        offset = 0;
                        // A new version of the file: its old hash and times no longer apply.
                        dto.size = requested.size;
                        dto.sha256 = None;
                        dto.metadata = None;
                        Some(resume::restart::SOURCE_CHANGED)
                    }
                    Some(requested) => {
                        let reason = resume::check_part(entry, requested.size);
                        offset = entry.offset;
                        reason
                    }
                    None => Some(resume::restart::SOURCE_MISSING),
                };
                files.push(ResumeFileV2 {
                    dto,
                    done: entry.done,
                    path: entry.path.clone(),
                    sha256: entry.sha256.clone(),
                    offset,
                    restart_reason: reason.map(str::to_string),
                    old_size,
                    declined: entry.declined,
                });
            }
            record.updated_at = resume::now();
            let _ = resume::save(&dir, &record);
            (record, files)
        })
        .await
        .map_err(|_| AppError::Status(StatusCode::INTERNAL_SERVER_ERROR))?
    };

    let (decision_tx, decision_rx) = oneshot::channel();
    let event = ServerEventV2::Resume {
        session_id: session_id.clone(),
        ip: client_info.ip,
        transfer_id: record.transfer_id.clone(),
        peer_id: peer_id.clone(),
        peer_alias: record.peer_alias.clone(),
        files: files.clone(),
        decision_tx,
    };
    if v2.event_tx.send(event).await.is_err() {
        return Err(AppError::Status(StatusCode::INTERNAL_SERVER_ERROR));
    }
    let decision = tokio::select! {
        decision = decision_rx => {
            decision.map_err(|_| AppError::Status(StatusCode::INTERNAL_SERVER_ERROR))?
        }
        _ = cancelled.cancelled() => return Err(forbidden()),
    };
    let PrepareUploadDecisionV2::Accept(accepted) = decision else {
        pending_guard.clear().await;
        return Err(forbidden());
    };

    // The answer about the changed files is in: remember it before anything is sent.
    let record = match files.iter().any(|f| f.old_size.is_some()) {
        false => record,
        true => {
            let dir = dir.clone();
            let transfer_id = record.transfer_id.clone();
            let changed: Vec<_> = files
                .iter()
                .filter(|f| f.old_size.is_some())
                .map(|f| (f.dto.clone(), accepted.contains(&f.dto.id)))
                .collect();
            tokio::task::spawn_blocking(move || apply_decision(&dir, &transfer_id, changed))
                .await
                .ok()
                .flatten()
                .ok_or_else(forbidden)?
        }
    };

    let mut states = HashMap::new();
    let mut session_files = HashMap::new();
    for file in files {
        let id = file.dto.id.clone();
        let declined = file.declined || (file.old_size.is_some() && !accepted.contains(&id));
        if file.done || declined {
            states.insert(
                id,
                ResumeFileStateDto {
                    done: file.done,
                    declined,
                    ..Default::default()
                },
            );
            continue;
        }
        if !accepted.contains(&id)
            || file.restart_reason.as_deref() == Some(resume::restart::SOURCE_MISSING)
        {
            continue;
        }
        let token = Uuid::new_v4().to_string();
        states.insert(
            id.clone(),
            ResumeFileStateDto {
                done: false,
                declined: false,
                token: Some(token.clone()),
                offset: file.offset,
                prefix_sha256: record.files.get(&id).and_then(|f| f.prefix_sha256.clone()),
                restart_reason: file.restart_reason,
            },
        );
        session_files.insert(
            id,
            SessionFileV2 {
                dto: file.dto,
                token,
                status: FileStatusV2::Pending,
                attempts: 0,
                offset: file.offset,
                uploaded: None,
            },
        );
    }

    if v2.offers_receipts {
        v2.receipts.lock().await.open(
            session_id.clone(),
            peer_id.clone(),
            record.transfer_id.clone(),
        );
    }
    {
        let mut slot = v2.session.lock().await;
        *slot = (!session_files.is_empty()).then(|| {
            SessionStateV2::Active(UploadSessionV2 {
                session_id: session_id.clone(),
                sender_ip: client_info.ip,
                files: session_files,
                resume: Some(SessionResume {
                    transfer_id: record.transfer_id.clone(),
                    peer_id,
                    cancel: CancellationToken::new(),
                }),
            })
        });
    }
    pending_guard.disarm();

    let accounts = v2.offers_receipts && understands_accounts;

    Ok(JsonResponse {
        status: StatusCode::OK,
        body: ResumeResponseDto {
            session_id,
            files: states,
            neusend_receipt: v2.offers_receipts.then_some(1),
            neusend_accounts: accounts.then_some(1),
            neusend_account: accounts.then(|| receipt_account(&v2)).flatten(),
        },
    })
}

pub(crate) async fn cancel(
    req: Request<Incoming>,
    state: AppState,
    client_info: RequestClientInfo,
) -> Result<Response<BoxedBody>, AppError> {
    let v2 = require_v2(&state)?;
    let query = parse_query(req.uri().query());
    let session_id = query.get("sessionId");

    // A pending prepare-upload request: the sender does not know the session
    // ID yet (it is part of the response), so a cancel from the pending
    // sender's address is accepted without one.
    let pending_cancelled = {
        let slot = v2.session.lock().await;
        match slot.as_ref() {
            Some(SessionStateV2::Pending(pending))
                if pending.sender_ip == client_info.ip
                    && session_id.is_none_or(|id| *id == pending.session_id) =>
            {
                tracing::info!(
                    "Pending upload session cancelled by sender: {}",
                    pending.session_id
                );
                // The waiting prepare-upload handler frees the slot and
                // notifies the application.
                pending.cancel.cancel();
                true
            }
            _ => false,
        }
    };

    if pending_cancelled {
        return Ok(Response::new(empty_body()));
    }

    if let Some(session_id) = session_id {
        v2.receipts.lock().await.touch(session_id);

        let cancelled = {
            let mut slot = v2.session.lock().await;
            match slot.as_ref() {
                Some(SessionStateV2::Active(session))
                    if session.session_id == *session_id && session.sender_ip == client_info.ip =>
                {
                    *slot = None;
                    true
                }
                _ => false,
            }
        };

        if cancelled {
            tracing::info!("Upload session cancelled by sender: {session_id}");
            let _ = v2
                .event_tx
                .send(ServerEventV2::SessionEnd {
                    session_id: session_id.clone(),
                    reason: SessionEndReasonV2::Cancelled,
                })
                .await;
        } else {
            // Not one of our upload sessions: the remote device may be
            // cancelling a transfer this application is sending to it.
            let _ = v2
                .event_tx
                .send(ServerEventV2::CancelReceived {
                    ip: client_info.ip,
                    session_id: session_id.clone(),
                })
                .await;
        }
    }

    Ok(Response::new(empty_body()))
}

fn require_v2(state: &AppState) -> Result<Arc<V2State>, AppError> {
    state
        .v2
        .clone()
        .ok_or(AppError::Status(StatusCode::NOT_FOUND))
}

fn invalid_token_error() -> AppError {
    AppError::Message(
        StatusCode::FORBIDDEN,
        "Invalid token or IP address".to_string(),
    )
}

/// Frees a claimed `Pending` session slot unless a session was created.
///
/// The cleanup also runs on drop so the slot is not leaked
/// when the request future is cancelled (e.g. the sender disconnected
/// while the application was still deciding).
struct PendingSessionGuard {
    v2: Arc<V2State>,
    session_id: String,
    armed: bool,
}

impl PendingSessionGuard {
    fn new(v2: Arc<V2State>, session_id: String) -> Self {
        Self {
            v2,
            session_id,
            armed: true,
        }
    }

    /// Disarms the guard after the pending slot was replaced by an active session.
    fn disarm(&mut self) {
        self.armed = false;
    }

    /// Frees the pending slot immediately.
    async fn clear(&mut self) {
        self.armed = false;
        clear_pending_session(&self.v2).await;
    }
}

impl Drop for PendingSessionGuard {
    fn drop(&mut self) {
        if !self.armed {
            return;
        }
        let v2 = self.v2.clone();
        let session_id = std::mem::take(&mut self.session_id);
        tokio::spawn(async move {
            clear_pending_session(&v2).await;
            // The application may still be waiting for a decision; tell it
            // that answering is pointless now.
            let _ = v2
                .event_tx
                .send(ServerEventV2::PrepareUploadAborted { session_id })
                .await;
        });
    }
}

async fn clear_pending_session(v2: &V2State) {
    let mut slot = v2.session.lock().await;
    if matches!(*slot, Some(SessionStateV2::Pending(_))) {
        *slot = None;
    }
}

/// Sets the final status of a file after an upload attempt.
///
/// The cleanup also runs on drop (as a failure) so the file is not stuck
/// in progress when the request future is cancelled mid-transfer.
struct UploadGuard {
    v2: Arc<V2State>,
    session_id: String,
    file_id: String,
    armed: bool,
}

impl UploadGuard {
    fn new(v2: Arc<V2State>, session_id: String, file_id: String) -> Self {
        Self {
            v2,
            session_id,
            file_id,
            armed: true,
        }
    }

    async fn finish(&mut self, result: SaveResult) {
        self.armed = false;
        finalize_file(&self.v2, &self.session_id, &self.file_id, result).await;
    }
}

impl Drop for UploadGuard {
    fn drop(&mut self) {
        if !self.armed {
            return;
        }
        let v2 = self.v2.clone();
        let session_id = std::mem::take(&mut self.session_id);
        let file_id = std::mem::take(&mut self.file_id);
        tokio::spawn(async move {
            finalize_file(&v2, &session_id, &file_id, SaveResult::Failed).await;
        });
    }
}

/// How often an upload of the same file may be started, i.e. how often a
/// sender may retry a file after a checksum mismatch.
/// Senders must not retry more often than this (see the upload isolate).
const MAX_UPLOAD_ATTEMPTS: u8 = 3;

/// Sets the final status of a file and ends the session once all files are done.
///
/// A checksum mismatch resets the file to [FileStatusV2::Pending] (as long as
/// [MAX_UPLOAD_ATTEMPTS] is not exhausted) so the sender can retry the upload
/// with the same token; the session stays active in that case.
async fn finalize_file(v2: &V2State, session_id: &str, file_id: &str, result: SaveResult) {
    let session_ended = {
        let mut slot = v2.session.lock().await;
        let Some(SessionStateV2::Active(session)) = slot.as_mut() else {
            return;
        };
        if session.session_id != session_id {
            return;
        }
        if let Some(file) = session.files.get_mut(file_id) {
            if matches!(
                file.status,
                FileStatusV2::InProgress | FileStatusV2::Uploaded
            ) {
                file.status = match result {
                    SaveResult::Success => FileStatusV2::Finished,
                    SaveResult::HashMismatch if file.attempts < MAX_UPLOAD_ATTEMPTS => {
                        FileStatusV2::Pending
                    }
                    SaveResult::Failed | SaveResult::HashMismatch => FileStatusV2::Failed,
                };
            }
        }
        match session.is_complete() {
            true => {
                *slot = None;
                true
            }
            false => false,
        }
    };

    if session_ended {
        tracing::info!("Upload session finished: {session_id}");
        let _ = v2
            .event_tx
            .send(ServerEventV2::SessionEnd {
                session_id: session_id.to_string(),
                reason: SessionEndReasonV2::Finished,
            })
            .await;
    }
}
