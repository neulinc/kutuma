//! Kutuma transfer receipts (Modified by Neulinc: new module).
//!
//! Each device writes a [Statement] of what it observed and signs the exact
//! bytes with the RSA key of its TLS certificate. A receipt file holds one or
//! two such statements. See `neusend-kit/docs/kutuma/RECEIPTS.md`.
//!
//! Everything read here may come from another device and is untrusted.

pub mod accounts;

use crate::crypto::cert::fingerprint_from_cert_der;
use base64::engine::general_purpose::STANDARD;
use base64::Engine;
use ring::signature::{RsaKeyPair, UnparsedPublicKey, RSA_PSS_2048_8192_SHA256, RSA_PSS_SHA256};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashSet};
use time::format_description::well_known::Rfc3339;
use time::OffsetDateTime;
use x509_parser::certificate::X509Certificate;
use x509_parser::prelude::FromDer;

/// Domain separation, so a signature cannot be confused with another use of the key.
const SIGNING_PREFIX: &[u8] = b"neusend-receipt-v1\0";

const FORMAT: &str = "neusend-receipt";
const ALGORITHM: &str = "rsa-pss-sha256";
const VERSION: u32 = 1;

pub const MAX_STATEMENT_BYTES: usize = 4 * 1024 * 1024;
/// A signed statement as sent over the network (base64 plus certificate).
pub const MAX_ENVELOPE_BYTES: usize = 6 * 1024 * 1024;
pub const MAX_FILE_BYTES: usize = 10 * 1024 * 1024;
const MAX_FILES: usize = 10_000;
const MAX_DEVICE_NAME: usize = 64;
const MAX_FILE_NAME: usize = 1024;
const MAX_ID: usize = 128;
const MAX_SIZE: u64 = (1 << 53) - 1;

#[derive(Debug, thiserror::Error)]
pub enum ReceiptError {
    #[error("Invalid receipt: {0}")]
    Invalid(&'static str),

    #[error("The signature does not match")]
    Signature,
}

type Result<T> = std::result::Result<T, ReceiptError>;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Role {
    Sender,
    Receiver,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum AcceptedBy {
    Person,
    QuickSave,
    QuickSaveFavorite,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum TransferResult {
    Complete,
    Partial,
    Cancelled,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum FileStatus {
    Done,
    Failed,
    NotAccepted,
    NotFinished,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct StatementFile {
    pub id: String,
    pub name: String,
    pub size: u64,
    pub sha256: Option<String>,
    pub status: FileStatus,
}

/// What one device observed.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Statement {
    pub version: u32,
    pub role: Role,
    pub transfer_id: String,
    pub sender_id: String,
    pub receiver_id: String,
    pub sender_name: String,
    pub receiver_name: String,
    pub started_at: String,
    pub finished_at: String,
    pub accepted_by: Option<AcceptedBy>,
    pub result: TransferResult,
    pub files: Vec<StatementFile>,
    /// The transfer was interrupted and continued. Left out otherwise, so that older versions can read the statement.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub resumed: bool,
}

impl Statement {
    pub fn signer_id(&self) -> &str {
        match self.role {
            Role::Sender => &self.sender_id,
            Role::Receiver => &self.receiver_id,
        }
    }

    fn validate(&self) -> Result<()> {
        let invalid = ReceiptError::Invalid;
        let is_hex = |s: &str| s.len() == 64 && s.bytes().all(|b| b.is_ascii_hexdigit());
        if self.version != VERSION {
            return Err(invalid("unknown version"));
        }
        if self.transfer_id.is_empty() || self.transfer_id.len() > MAX_ID {
            return Err(invalid("transfer ID"));
        }
        if !is_hex(&self.sender_id) || !is_hex(&self.receiver_id) {
            return Err(invalid("device ID"));
        }
        if self.sender_name.chars().count() > MAX_DEVICE_NAME
            || self.receiver_name.chars().count() > MAX_DEVICE_NAME
        {
            return Err(invalid("device name too long"));
        }
        for time in [&self.started_at, &self.finished_at] {
            if time.len() > 40 || OffsetDateTime::parse(time, &Rfc3339).is_err() {
                return Err(invalid("time"));
            }
        }
        if self.files.len() > MAX_FILES {
            return Err(invalid("too many files"));
        }
        let mut ids = HashSet::new();
        for file in &self.files {
            if file.id.is_empty() || file.id.len() > MAX_ID || !ids.insert(&file.id) {
                return Err(invalid("file ID"));
            }
            if file.name.chars().count() > MAX_FILE_NAME {
                return Err(invalid("file name too long"));
            }
            if file.size > MAX_SIZE {
                return Err(invalid("file size"));
            }
            if file.sha256.as_deref().is_some_and(|hash| !is_hex(hash)) {
                return Err(invalid("hash"));
            }
        }
        Ok(())
    }
}

/// A statement with its signature.
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Envelope {
    pub statement: String,
    pub alg: String,
    pub certificate: String,
    pub signature: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ReceiptFile {
    pub format: String,
    pub version: u32,
    /// This device's unsigned note on why there is only one statement.
    pub solo_reason: Option<String>,
    pub statements: Vec<Envelope>,
}

fn pem_contents(pem: &str) -> Result<pem::Pem> {
    pem::parse(pem).map_err(|_| ReceiptError::Invalid("PEM"))
}

/// Signs `statement_json` with the device identity. The statement must be valid
/// and name this certificate as the device of its role.
pub fn sign(
    statement_json: &str,
    private_key_pem: &str,
    certificate_pem: &str,
) -> Result<Envelope> {
    let certificate = pem_contents(certificate_pem)?;
    let statement = parse_statement(statement_json.as_bytes())?;
    if !statement
        .signer_id()
        .eq_ignore_ascii_case(&fingerprint_from_cert_der(certificate.contents()))
    {
        return Err(ReceiptError::Invalid("statement is not about this device"));
    }

    let signature = sign_bytes(SIGNING_PREFIX, statement_json.as_bytes(), private_key_pem)?;

    Ok(Envelope {
        statement: STANDARD.encode(statement_json),
        alg: ALGORITHM.to_string(),
        certificate: STANDARD.encode(certificate.contents()),
        signature: STANDARD.encode(signature),
    })
}

fn sign_bytes(prefix: &[u8], bytes: &[u8], private_key_pem: &str) -> Result<Vec<u8>> {
    let key = pem_contents(private_key_pem)?;
    let key = match key.tag() {
        "RSA PRIVATE KEY" => RsaKeyPair::from_der(key.contents()),
        _ => RsaKeyPair::from_pkcs8(key.contents()),
    }
    .map_err(|_| ReceiptError::Invalid("private key"))?;

    let message = [prefix, bytes].concat();
    let mut signature = vec![0; key.public().modulus_len()];
    key.sign(
        &RSA_PSS_SHA256,
        &ring::rand::SystemRandom::new(),
        &message,
        &mut signature,
    )
    .map_err(|_| ReceiptError::Invalid("signing failed"))?;
    Ok(signature)
}

fn parse_statement(bytes: &[u8]) -> Result<Statement> {
    if bytes.len() > MAX_STATEMENT_BYTES {
        return Err(ReceiptError::Invalid("statement too large"));
    }
    // serde rejects unknown and duplicate fields.
    let statement: Statement =
        serde_json::from_slice(bytes).map_err(|_| ReceiptError::Invalid("statement"))?;
    statement.validate()?;
    Ok(statement)
}

/// The content of an envelope, and whether its signature checks out: the
/// signature verifies with the attached certificate, and that certificate is
/// the device the statement names for its role.
pub fn open(envelope: &Envelope) -> Result<(Statement, bool)> {
    if envelope.statement.len() > MAX_STATEMENT_BYTES * 2 {
        return Err(ReceiptError::Invalid("statement too large"));
    }
    let bytes = STANDARD
        .decode(&envelope.statement)
        .map_err(|_| ReceiptError::Invalid("statement encoding"))?;
    let statement = parse_statement(&bytes)?;
    Ok((
        statement.clone(),
        verify_signature(envelope, &bytes, statement.signer_id()).is_ok(),
    ))
}

fn verify_signature(envelope: &Envelope, statement: &[u8], signer_id: &str) -> Result<()> {
    if envelope.alg != ALGORITHM {
        return Err(ReceiptError::Signature);
    }
    let decode = |s: &str| STANDARD.decode(s).map_err(|_| ReceiptError::Signature);
    let certificate = decode(&envelope.certificate)?;
    if !fingerprint_from_cert_der(&certificate).eq_ignore_ascii_case(signer_id) {
        return Err(ReceiptError::Signature);
    }
    verify_bytes(
        SIGNING_PREFIX,
        statement,
        &envelope.certificate,
        &envelope.signature,
    )
}

/// Checks a signature of the key of `certificate` (base64 DER).
fn verify_bytes(prefix: &[u8], bytes: &[u8], certificate: &str, signature: &str) -> Result<()> {
    let decode = |s: &str| STANDARD.decode(s).map_err(|_| ReceiptError::Signature);
    let certificate = decode(certificate)?;
    let (rest, parsed) =
        X509Certificate::from_der(&certificate).map_err(|_| ReceiptError::Signature)?;
    if !rest.is_empty() {
        return Err(ReceiptError::Signature);
    }
    UnparsedPublicKey::new(
        &RSA_PSS_2048_8192_SHA256,
        parsed.public_key().subject_public_key.data.as_ref(),
    )
    .verify(&[prefix, bytes].concat(), &decode(signature)?)
    .map_err(|_| ReceiptError::Signature)
}

/// What the other side of a transfer is expected to have signed.
pub struct PeerExpectation<'a> {
    /// The fingerprint of the certificate of the peer of this transfer.
    pub peer_id: &'a str,
    /// This device.
    pub own_id: &'a str,
    pub peer_role: Role,
    pub transfer_id: &'a str,
}

/// Accepts a statement received from the peer only if it is signed by the
/// certificate of that very peer and names this session and both devices.
pub fn accept_peer(envelope_json: &str, expected: &PeerExpectation) -> Result<Envelope> {
    if envelope_json.len() > MAX_ENVELOPE_BYTES {
        return Err(ReceiptError::Invalid("too large"));
    }
    let envelope = accounts::without_note(envelope_json)?;
    let (statement, signed) = open(&envelope)?;
    if !signed || !statement.signer_id().eq_ignore_ascii_case(expected.peer_id) {
        return Err(ReceiptError::Signature);
    }
    let (sender, receiver) = match expected.peer_role {
        Role::Sender => (expected.peer_id, expected.own_id),
        Role::Receiver => (expected.own_id, expected.peer_id),
    };
    if statement.role != expected.peer_role
        || statement.transfer_id != expected.transfer_id
        || !statement.sender_id.eq_ignore_ascii_case(sender)
        || !statement.receiver_id.eq_ignore_ascii_case(receiver)
    {
        return Err(ReceiptError::Invalid("statement is about another transfer"));
    }
    Ok(envelope)
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct VerdictFile {
    pub id: String,
    pub name: String,
    pub size: u64,
    pub sent_sha256: Option<String>,
    pub written_sha256: Option<String>,
    pub sender_status: Option<FileStatus>,
    pub receiver_status: Option<FileStatus>,
    /// Both devices signed, and what was sent is what was written.
    pub verified: bool,
    /// The two devices disagree about the content.
    pub mismatch: bool,
}

/// The result of checking a receipt file.
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Verdict {
    pub signed_by_both: bool,
    /// A signature does not match, or the two statements are about different transfers.
    pub broken: bool,
    /// The role of the only statement, if there is just one.
    pub solo_role: Option<Role>,
    pub solo_reason: Option<String>,
    pub transfer_id: String,
    pub sender_id: String,
    pub receiver_id: String,
    pub sender_name: String,
    pub receiver_name: String,
    pub started_at: String,
    pub finished_at: String,
    pub accepted_by: Option<AcceptedBy>,
    pub result: TransferResult,
    pub resumed: bool,
    pub files: Vec<VerdictFile>,
    /// Windows account names as reported by the devices. Not verified by anything.
    pub sender_accounts: Vec<String>,
    pub receiver_accounts: Vec<String>,
    pub account_note_invalid: bool,
}

/// Checks a receipt file.
pub fn check(file_json: &str) -> Result<Verdict> {
    if file_json.len() > MAX_FILE_BYTES {
        return Err(ReceiptError::Invalid("file too large"));
    }
    let file: ReceiptFile =
        serde_json::from_str(file_json).map_err(|_| ReceiptError::Invalid("not a receipt"))?;
    if file.format != FORMAT || file.version != VERSION {
        return Err(ReceiptError::Invalid("unknown format or version"));
    }
    if file.statements.is_empty() || file.statements.len() > 2 {
        return Err(ReceiptError::Invalid("number of statements"));
    }

    let opened = file
        .statements
        .iter()
        .map(open)
        .collect::<Result<Vec<_>>>()?;
    let by_role = |role| opened.iter().find(|(s, _)| s.role == role).map(|(s, _)| s);
    let sender = by_role(Role::Sender);
    let receiver = by_role(Role::Receiver);
    if opened.len() == 2 && (sender.is_none() || receiver.is_none()) {
        return Err(ReceiptError::Invalid("two statements of the same role"));
    }

    let same_transfer = match (sender, receiver) {
        (Some(s), Some(r)) => {
            s.transfer_id == r.transfer_id
                && s.sender_id.eq_ignore_ascii_case(&r.sender_id)
                && s.receiver_id.eq_ignore_ascii_case(&r.receiver_id)
        }
        _ => true,
    };
    let broken = !same_transfer || opened.iter().any(|(_, signed)| !signed);
    let signed_by_both = opened.len() == 2 && !broken;

    let mut files: BTreeMap<&str, (Option<&StatementFile>, Option<&StatementFile>)> =
        BTreeMap::new();
    let mut order = Vec::new();
    for (statement, _) in &opened {
        for f in &statement.files {
            let entry = files.entry(&f.id).or_insert_with(|| {
                order.push(f.id.as_str());
                (None, None)
            });
            match statement.role {
                Role::Sender => entry.0 = Some(f),
                Role::Receiver => entry.1 = Some(f),
            }
        }
    }
    let files = order
        .into_iter()
        .map(|id| {
            let (sent, written) = files[id];
            let shown = sent.or(written).expect("listed by a statement");
            let sent_sha256 = sent
                .and_then(|f| f.sha256.clone())
                .map(|h| h.to_lowercase());
            let written_sha256 = written
                .and_then(|f| f.sha256.clone())
                .map(|h| h.to_lowercase());
            let mismatch = match (sent, written) {
                (Some(s), Some(w)) => {
                    s.size != w.size
                        || s.name != w.name
                        || matches!((&sent_sha256, &written_sha256), (Some(a), Some(b)) if a != b)
                }
                _ => false,
            };
            let done = |f: Option<&StatementFile>| f.is_some_and(|f| f.status == FileStatus::Done);
            VerdictFile {
                id: id.to_string(),
                name: shown.name.clone(),
                size: shown.size,
                verified: signed_by_both
                    && !mismatch
                    && done(sent)
                    && done(written)
                    && sent_sha256.is_some()
                    && sent_sha256 == written_sha256,
                mismatch,
                sent_sha256,
                written_sha256,
                sender_status: sent.map(|f| f.status),
                receiver_status: written.map(|f| f.status),
            }
        })
        .collect();

    let accounts = accounts::read(file.solo_reason, &file.statements);

    // The receiver knows who accepted; the times shown are those of the sender, if present.
    let main = sender.or(receiver).expect("at least one statement");
    Ok(Verdict {
        signed_by_both,
        broken,
        solo_role: (opened.len() == 1).then(|| main.role),
        solo_reason: accounts.reason,
        sender_accounts: accounts.sender,
        receiver_accounts: accounts.receiver,
        account_note_invalid: accounts.invalid,
        transfer_id: main.transfer_id.clone(),
        sender_id: main.sender_id.to_uppercase(),
        receiver_id: main.receiver_id.to_uppercase(),
        sender_name: main.sender_name.clone(),
        receiver_name: main.receiver_name.clone(),
        started_at: main.started_at.clone(),
        finished_at: main.finished_at.clone(),
        accepted_by: receiver.and_then(|r| r.accepted_by),
        result: receiver.map_or(main.result, |r| r.result),
        resumed: opened.iter().any(|(s, _)| s.resumed),
        files,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto::cert::{generate_self_signed, SelfSignedCert};

    const HASH_A: &str = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    const HASH_B: &str = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";

    struct Pair {
        sender: SelfSignedCert,
        receiver: SelfSignedCert,
    }

    fn pair() -> Pair {
        Pair {
            sender: generate_self_signed().unwrap(),
            receiver: generate_self_signed().unwrap(),
        }
    }

    fn statement(pair: &Pair, role: Role, hash: &str) -> Statement {
        Statement {
            version: 1,
            role,
            transfer_id: "session-1".into(),
            sender_id: pair.sender.fingerprint.clone(),
            receiver_id: pair.receiver.fingerprint.clone(),
            sender_name: "Dapper Wolf".into(),
            receiver_name: "Swift Falcon".into(),
            started_at: "2026-12-31T14:14:05-05:00".into(),
            finished_at: "2026-12-31T14:14:09-05:00".into(),
            accepted_by: (role == Role::Receiver).then_some(AcceptedBy::Person),
            result: TransferResult::Complete,
            files: vec![StatementFile {
                id: "f1".into(),
                name: "Exhibit A.pdf".into(),
                size: 10,
                sha256: Some(hash.into()),
                status: FileStatus::Done,
            }],
            resumed: false,
        }
    }

    fn signed(statement: &Statement, by: &SelfSignedCert) -> Envelope {
        sign(
            &serde_json::to_string(statement).unwrap(),
            &by.private_key_pem,
            &by.certificate_pem,
        )
        .unwrap()
    }

    fn file(statements: Vec<Envelope>) -> String {
        serde_json::to_string(&ReceiptFile {
            format: FORMAT.into(),
            version: 1,
            solo_reason: None,
            statements,
        })
        .unwrap()
    }

    fn both(pair: &Pair, sent: &str, written: &str) -> Vec<Envelope> {
        vec![
            signed(&statement(pair, Role::Sender, sent), &pair.sender),
            signed(&statement(pair, Role::Receiver, written), &pair.receiver),
        ]
    }

    #[test]
    fn two_signatures_check_out() {
        let pair = pair();
        let verdict = check(&file(both(&pair, HASH_A, HASH_A))).unwrap();
        assert!(verdict.signed_by_both);
        assert!(!verdict.broken);
        assert!(verdict.files[0].verified);
    }

    #[test]
    fn one_statement_is_never_verified() {
        let pair = pair();
        let only = vec![signed(
            &statement(&pair, Role::Sender, HASH_A),
            &pair.sender,
        )];
        let verdict = check(&file(only)).unwrap();
        assert!(!verdict.signed_by_both);
        assert!(!verdict.broken);
        assert_eq!(verdict.solo_role, Some(Role::Sender));
        assert!(!verdict.files[0].verified);
    }

    #[test]
    fn hash_mismatch_is_signed_but_never_verified() {
        let pair = pair();
        let verdict = check(&file(both(&pair, HASH_A, HASH_B))).unwrap();
        assert!(verdict.signed_by_both);
        assert!(verdict.files[0].mismatch);
        assert!(!verdict.files[0].verified);
    }

    #[test]
    fn tampering_breaks_the_signatures() {
        let pair = pair();
        let other = generate_self_signed().unwrap();
        let good = both(&pair, HASH_A, HASH_A);

        // A changed statement.
        let mut statements = good.clone();
        let mut changed = statement(&pair, Role::Receiver, HASH_A);
        changed.files[0].name = "Exhibit B.pdf".into();
        statements[1].statement = STANDARD.encode(serde_json::to_string(&changed).unwrap());
        // A changed signature.
        let mut bad_signature = good.clone();
        let mut bytes = STANDARD.decode(&bad_signature[0].signature).unwrap();
        bytes[10] ^= 1;
        bad_signature[0].signature = STANDARD.encode(bytes);
        // Another certificate.
        let mut bad_certificate = good.clone();
        bad_certificate[0].certificate =
            STANDARD.encode(pem::parse(&other.certificate_pem).unwrap().contents());

        for statements in [statements, bad_signature, bad_certificate] {
            let verdict = check(&file(statements)).unwrap();
            assert!(verdict.broken);
            assert!(!verdict.signed_by_both);
            assert!(!verdict.files[0].verified);
        }
    }

    #[test]
    fn a_resumed_transfer_is_verified_only_if_the_whole_file_matched() {
        let pair = pair();
        let resumed = |written| {
            let mut sent = statement(&pair, Role::Sender, HASH_A);
            sent.resumed = true;
            let mut received = statement(&pair, Role::Receiver, written);
            received.resumed = true;
            let statements = vec![
                signed(&sent, &pair.sender),
                signed(&received, &pair.receiver),
            ];
            check(&file(statements)).unwrap()
        };
        let verdict = resumed(HASH_A);
        assert!(verdict.resumed && verdict.signed_by_both && verdict.files[0].verified);
        let verdict = resumed(HASH_B);
        assert!(verdict.resumed && !verdict.files[0].verified);

        // Older versions reject unknown fields, so the field is only there when it says something.
        let plain = serde_json::to_string(&statement(&pair, Role::Sender, HASH_A)).unwrap();
        assert!(!plain.contains("resumed"));
    }

    #[test]
    fn statements_of_different_transfers_do_not_combine() {
        let pair = pair();
        let mut second = statement(&pair, Role::Receiver, HASH_A);
        second.transfer_id = "session-2".into();
        let statements = vec![
            signed(&statement(&pair, Role::Sender, HASH_A), &pair.sender),
            signed(&second, &pair.receiver),
        ];
        let verdict = check(&file(statements)).unwrap();
        assert!(verdict.broken);
        assert!(!verdict.signed_by_both);
    }

    #[test]
    fn only_the_peer_of_the_transfer_can_countersign() {
        let pair = pair();
        let expected = |transfer_id| PeerExpectation {
            peer_id: &pair.receiver.fingerprint,
            own_id: &pair.sender.fingerprint,
            peer_role: Role::Receiver,
            transfer_id,
        };
        let good = serde_json::to_string(&signed(
            &statement(&pair, Role::Receiver, HASH_A),
            &pair.receiver,
        ))
        .unwrap();
        assert!(accept_peer(&good, &expected("session-1")).is_ok());
        assert!(accept_peer(&good, &expected("session-2")).is_err());

        // A validly signed statement of a third device claiming to be the receiver.
        let intruder = Pair {
            sender: pair.sender,
            receiver: generate_self_signed().unwrap(),
        };
        let bad = serde_json::to_string(&signed(
            &statement(&intruder, Role::Receiver, HASH_A),
            &intruder.receiver,
        ))
        .unwrap();
        let expected = PeerExpectation {
            peer_id: &pair.receiver.fingerprint,
            own_id: &intruder.sender.fingerprint,
            peer_role: Role::Receiver,
            transfer_id: "session-1",
        };
        assert!(accept_peer(&bad, &expected).is_err());
    }

    #[test]
    fn a_device_cannot_sign_for_another() {
        let pair = pair();
        let json = serde_json::to_string(&statement(&pair, Role::Receiver, HASH_A)).unwrap();
        assert!(sign(
            &json,
            &pair.sender.private_key_pem,
            &pair.sender.certificate_pem
        )
        .is_err());
    }

    #[test]
    fn malformed_and_oversized_input_is_rejected() {
        let pair = pair();
        let valid = statement(&pair, Role::Sender, HASH_A);
        let reject = |change: &dyn Fn(&mut Statement)| {
            let mut s = valid.clone();
            change(&mut s);
            assert!(parse_statement(&serde_json::to_vec(&s).unwrap()).is_err());
        };
        reject(&|s| s.version = 2);
        reject(&|s| s.sender_name = "x".repeat(65));
        reject(&|s| s.files[0].name = "x".repeat(1025));
        reject(&|s| s.files[0].sha256 = Some("zz".into()));
        reject(&|s| s.files[0].size = 1 << 53);
        reject(&|s| s.started_at = "yesterday".into());
        reject(&|s| s.files.push(s.files[0].clone()));

        let json = serde_json::to_string(&valid).unwrap();
        for bad in [
            json.replacen('{', r#"{"extra":1,"#, 1),
            json.replacen('{', r#"{"version":1,"#, 1),
        ] {
            assert!(parse_statement(bad.as_bytes()).is_err());
        }
        assert!(check(&"x".repeat(MAX_FILE_BYTES + 1)).is_err());
        assert!(check("{}").is_err());
    }
}
