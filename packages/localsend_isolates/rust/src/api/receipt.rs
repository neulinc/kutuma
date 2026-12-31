//! NeuSend transfer receipts (Modified by Neulinc: new file).

use localsend::receipt::{self, PeerExpectation, Role};

/// Signs a statement of this device and returns the envelope as JSON.
pub fn sign_receipt(
    statement: String,
    private_key: String,
    certificate: String,
) -> anyhow::Result<String> {
    let envelope = receipt::sign(&statement, &private_key, &certificate)?;
    Ok(localsend::serde_json::to_string(&envelope)?)
}

/// Fails unless the peer's envelope is signed by the certificate of the peer of
/// this transfer and names this session and both devices.
pub fn accept_receipt(
    envelope: String,
    peer_id: String,
    own_id: String,
    peer_is_sender: bool,
    transfer_id: String,
) -> anyhow::Result<()> {
    receipt::accept_peer(
        &envelope,
        &PeerExpectation {
            peer_id: &peer_id,
            own_id: &own_id,
            peer_role: if peer_is_sender {
                Role::Sender
            } else {
                Role::Receiver
            },
            transfer_id: &transfer_id,
        },
    )?;
    Ok(())
}

/// Checks the content of a receipt file and returns the verdict as JSON.
pub fn check_receipt(file: String) -> anyhow::Result<String> {
    Ok(localsend::serde_json::to_string(&receipt::check(&file)?)?)
}

/// The SHA-256 (lowercase hex) of the file as it is on disk.
pub async fn hash_saved_file(path: String) -> anyhow::Result<String> {
    Ok(localsend::crypto::hash::sha256_file_content(
        localsend::model::transfer::FileContent::Path(path.into()),
        &Default::default(),
        |_| {},
    )
    .await?)
}
