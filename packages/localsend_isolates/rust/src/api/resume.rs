// Kutuma (Modified by Neulinc: new file): the unfinished incoming transfers of this device.
use localsend::http::server::common::resume;

pub struct RsUnfinishedTransfer {
    pub transfer_id: String,
    pub peer_id: String,
    pub peer_alias: String,
    /// Seconds since the Unix epoch.
    pub updated_at: u64,
    pub total_files: u32,
    pub done_files: u32,
    pub total_bytes: u64,
    pub received_bytes: u64,
}

/// Newest first. Removes the transfers that are too old.
pub fn list_unfinished_incoming(dir: String) -> Vec<RsUnfinishedTransfer> {
    resume::list(std::path::Path::new(&dir))
        .into_iter()
        .filter(|r| r.files.values().any(|f| !f.done && !f.declined))
        .map(|r| {
            // Declined files are no longer part of the transfer.
            let files = || r.files.values().filter(|f| !f.declined);
            RsUnfinishedTransfer {
                total_files: files().count() as u32,
                done_files: files().filter(|f| f.done).count() as u32,
                total_bytes: files().map(|f| f.size).sum(),
                received_bytes: files()
                    .map(|f| if f.done { f.size } else { f.offset })
                    .sum(),
                transfer_id: r.transfer_id,
                peer_id: r.peer_id,
                peer_alias: r.peer_alias,
                updated_at: r.updated_at,
            }
        })
        .collect()
}

/// Deletes the partial files of a transfer and forgets it. Saved files stay.
pub fn discard_unfinished_incoming(dir: String, transfer_id: String) {
    resume::discard(std::path::Path::new(&dir), &transfer_id);
}
