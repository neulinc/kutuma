//! Kutuma (Modified by Neulinc: new file): unfinished incoming transfers.
//! See `neusend-kit/docs/kutuma/RESUME.md`.
//!
//! One JSON file per transfer remembers who sent it, where each file goes and how much of it is safely on disk.

use crate::crypto::hash::to_hex;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::fs;
use std::io::{self, Read};
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

/// Appended to the name of a file that is not complete and checked yet.
pub const PART_EXTENSION: &str = "kutumapart";

/// Unfinished transfers are forgotten this long after their last activity.
pub const TTL: Duration = Duration::from_secs(7 * 24 * 60 * 60);

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct IncomingTransfer {
    pub transfer_id: String,
    /// The fingerprint of the certificate that started the transfer. Only it may resume.
    pub peer_id: String,
    pub peer_alias: String,
    /// Seconds since the Unix epoch.
    pub updated_at: u64,
    pub files: BTreeMap<String, IncomingFile>,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct IncomingFile {
    pub name: String,
    pub size: u64,
    /// The file metadata as offered, as JSON.
    pub dto: String,
    /// Where the file goes once complete; the saved file once [done](Self::done).
    pub path: Option<PathBuf>,
    pub part: Option<PathBuf>,
    /// Bytes of the part that were flushed to disk, and their SHA-256.
    pub offset: u64,
    pub prefix_sha256: Option<String>,
    pub done: bool,
    /// The file changed and was not accepted again.
    #[serde(default)]
    pub declined: bool,
    /// SHA-256 of the saved file, read back from disk.
    pub sha256: Option<String>,
}

/// Why a file starts again from its first byte.
pub mod restart {
    pub const PARTIAL_MISSING: &str = "partialMissing";
    pub const PARTIAL_ALTERED: &str = "partialAltered";
    pub const SOURCE_CHANGED: &str = "sourceChanged";
    /// Not a restart: the sender can no longer offer the file.
    pub const SOURCE_MISSING: &str = "sourceMissing";
}

pub fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs())
}

/// Transfer IDs come from the network and become file names.
fn record_path(dir: &Path, transfer_id: &str) -> Option<PathBuf> {
    uuid::Uuid::parse_str(transfer_id)
        .ok()
        .map(|id| dir.join(format!("{id}.json")))
}

pub fn load(dir: &Path, transfer_id: &str) -> Option<IncomingTransfer> {
    let record: IncomingTransfer =
        serde_json::from_slice(&fs::read(record_path(dir, transfer_id)?).ok()?).ok()?;
    (record.transfer_id == transfer_id && now().saturating_sub(record.updated_at) < TTL.as_secs())
        .then_some(record)
}

/// Writes the record atomically.
pub fn save(dir: &Path, record: &IncomingTransfer) -> io::Result<()> {
    let path = record_path(dir, &record.transfer_id)
        .ok_or_else(|| io::Error::other("invalid transfer ID"))?;
    fs::create_dir_all(dir)?;
    let temporary = path.with_extension("tmp");
    let file = fs::File::create(&temporary)?;
    serde_json::to_writer(&file, record)?;
    file.sync_all()?;
    drop(file);
    fs::rename(temporary, path)
}

fn records(dir: &Path) -> Vec<(PathBuf, IncomingTransfer)> {
    let Ok(entries) = fs::read_dir(dir) else {
        return Vec::new();
    };
    entries
        .flatten()
        .map(|entry| entry.path())
        .filter(|path| path.extension().is_some_and(|e| e == "json"))
        .filter_map(|path| {
            let record = serde_json::from_slice(&fs::read(&path).ok()?).ok()?;
            Some((path, record))
        })
        .collect()
}

/// The unfinished transfers, newest first. Expired ones are removed on the way.
pub fn list(dir: &Path) -> Vec<IncomingTransfer> {
    remove_expired(dir, now());
    let mut result: Vec<_> = records(dir).into_iter().map(|(_, record)| record).collect();
    result.sort_by_key(|r| std::cmp::Reverse(r.updated_at));
    result
}

pub fn remove_expired(dir: &Path, now: u64) {
    for (_, record) in records(dir) {
        if now.saturating_sub(record.updated_at) >= TTL.as_secs() {
            discard(dir, &record.transfer_id);
        }
    }
}

/// Deletes the partial files of a transfer and forgets it. Saved files stay.
pub fn discard(dir: &Path, transfer_id: &str) {
    let Some(path) = record_path(dir, transfer_id) else {
        return;
    };
    if let Ok(bytes) = fs::read(&path) {
        if let Ok(record) = serde_json::from_slice::<IncomingTransfer>(&bytes) {
            for file in record.files.values().filter(|f| !f.done) {
                // Only ever delete files that carry the partial extension.
                if let Some(part) = &file.part {
                    if part.extension().is_some_and(|e| e == PART_EXTENSION) {
                        let _ = fs::remove_file(part);
                    }
                }
            }
        }
    }
    let _ = fs::remove_file(path);
}

/// A hasher over the first `len` bytes of `path`. Fails if the file is shorter.
pub fn hash_prefix(path: &Path, len: u64) -> io::Result<Sha256> {
    let mut file = fs::File::open(path)?.take(len);
    let mut hasher = Sha256::new();
    let mut buffer = vec![0; 1024 * 1024];
    let mut total = 0;
    loop {
        let read = file.read(&mut buffer)?;
        if read == 0 {
            break;
        }
        hasher.update(&buffer[..read]);
        total += read as u64;
    }
    if total != len {
        return Err(io::ErrorKind::UnexpectedEof.into());
    }
    Ok(hasher)
}

pub fn hex_of(hasher: &Sha256) -> String {
    to_hex(&hasher.clone().finalize())
}

/// How far an unfinished file can continue. Resets it, with the reason, when the partial cannot be trusted.
pub fn check_part(file: &mut IncomingFile, size: u64) -> Option<&'static str> {
    let reason = if file.size != size {
        Some(restart::SOURCE_CHANGED)
    } else if file.offset == 0 {
        None
    } else {
        match &file.part {
            Some(part) if part.is_file() => {
                let intact = file.offset <= size
                    && hash_prefix(part, file.offset)
                        .is_ok_and(|h| Some(hex_of(&h)) == file.prefix_sha256);
                (!intact).then_some(restart::PARTIAL_ALTERED)
            }
            _ => Some(restart::PARTIAL_MISSING),
        }
    };
    if reason.is_some() {
        file.size = size;
        file.offset = 0;
        file.prefix_sha256 = None;
    }
    reason
}

/// `name.ext`, `name (2).ext`, ...
fn numbered(path: &Path, count: u32) -> PathBuf {
    if count == 1 {
        return path.to_path_buf();
    }
    let stem = path.file_stem().unwrap_or_default().to_string_lossy();
    let name = match path.extension() {
        Some(ext) => format!("{stem} ({count}).{}", ext.to_string_lossy()),
        None => format!("{stem} ({count})"),
    };
    path.with_file_name(name)
}

/// Creates a new, empty partial file next to `path`.
pub fn create_part(path: &Path) -> io::Result<PathBuf> {
    let name = path.file_name().unwrap_or_default().to_string_lossy();
    for count in 1..1000 {
        let suffix = match count {
            1 => String::new(),
            _ => format!(".{count}"),
        };
        let part = path.with_file_name(format!("{name}{suffix}.{PART_EXTENSION}"));
        match fs::File::create_new(&part) {
            Ok(_) => return Ok(part),
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(e),
        }
    }
    Err(io::ErrorKind::AlreadyExists.into())
}

/// Gives a complete partial its real name, or a numbered one: an existing file is never replaced.
pub fn move_into_place(part: &Path, path: &Path) -> io::Result<PathBuf> {
    for count in 1..1000 {
        let candidate = numbered(path, count);
        // A hard link fails if the name is taken.
        match fs::hard_link(part, &candidate) {
            Ok(()) => {
                let _ = fs::remove_file(part);
                return Ok(candidate);
            }
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
            // No hard links (e.g. exFAT): claim the name, then move over the claim.
            Err(_) => match fs::File::create_new(&candidate) {
                Ok(_) => {
                    if let Err(e) = fs::rename(part, &candidate) {
                        let _ = fs::remove_file(&candidate);
                        return Err(e);
                    }
                    return Ok(candidate);
                }
                Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
                Err(e) => return Err(e),
            },
        }
    }
    Err(io::ErrorKind::AlreadyExists.into())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp() -> PathBuf {
        let dir = std::env::temp_dir().join(format!("kutuma-resume-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn partial(dir: &Path, data: &[u8]) -> IncomingFile {
        let part = create_part(&dir.join("a.bin")).unwrap();
        fs::write(&part, data).unwrap();
        IncomingFile {
            name: "a.bin".into(),
            size: 10,
            path: Some(dir.join("a.bin")),
            part: Some(part),
            offset: 4,
            prefix_sha256: Some(to_hex(&Sha256::digest(b"0123"))),
            ..Default::default()
        }
    }

    #[test]
    fn a_partial_continues_only_if_it_is_intact() {
        let dir = temp();
        let mut file = partial(&dir, b"012345");
        assert_eq!(check_part(&mut file, 10), None);
        assert_eq!(file.offset, 4);

        fs::write(file.part.as_ref().unwrap(), b"0X2345").unwrap();
        assert_eq!(check_part(&mut file, 10), Some(restart::PARTIAL_ALTERED));
        assert_eq!(file.offset, 0);

        let mut short = partial(&dir, b"01");
        assert_eq!(check_part(&mut short, 10), Some(restart::PARTIAL_ALTERED));

        let mut gone = partial(&dir, b"0123");
        fs::remove_file(gone.part.as_ref().unwrap()).unwrap();
        assert_eq!(check_part(&mut gone, 10), Some(restart::PARTIAL_MISSING));

        let mut changed = partial(&dir, b"0123");
        assert_eq!(check_part(&mut changed, 11), Some(restart::SOURCE_CHANGED));
        assert_eq!(changed.size, 11);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn moving_into_place_never_replaces_a_file() {
        let dir = temp();
        fs::write(dir.join("a.txt"), b"old").unwrap();
        let part = create_part(&dir.join("a.txt")).unwrap();
        assert_eq!(part, dir.join("a.txt.kutumapart"));
        assert_eq!(
            create_part(&dir.join("a.txt")).unwrap(),
            dir.join("a.txt.2.kutumapart")
        );
        fs::write(&part, b"new").unwrap();
        let saved = move_into_place(&part, &dir.join("a.txt")).unwrap();
        assert_eq!(saved, dir.join("a (2).txt"));
        assert_eq!(fs::read(dir.join("a.txt")).unwrap(), b"old");
        assert_eq!(fs::read(saved).unwrap(), b"new");
        assert!(!part.exists());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn expired_and_discarded_transfers_lose_their_partials_only() {
        let dir = temp();
        let store = dir.join("store");
        fs::write(dir.join("done.bin"), b"x").unwrap();
        let mut record = IncomingTransfer {
            transfer_id: uuid::Uuid::new_v4().to_string(),
            peer_id: "A".into(),
            peer_alias: "A".into(),
            updated_at: now(),
            files: BTreeMap::new(),
        };
        record.files.insert("1".into(), partial(&dir, b"0123"));
        record.files.insert(
            "2".into(),
            IncomingFile {
                done: true,
                path: Some(dir.join("done.bin")),
                ..Default::default()
            },
        );
        save(&store, &record).unwrap();
        assert_eq!(list(&store), vec![record.clone()]);

        remove_expired(&store, now() + TTL.as_secs() - 60);
        assert!(load(&store, &record.transfer_id).is_some());
        remove_expired(&store, now() + TTL.as_secs() + 60);
        assert!(load(&store, &record.transfer_id).is_none());
        assert!(!record.files["1"].part.as_ref().unwrap().exists());
        assert!(dir.join("done.bin").exists());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_transfer_id_cannot_leave_the_directory() {
        assert!(record_path(Path::new("x"), "../../etc/passwd").is_none());
    }
}
