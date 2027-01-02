//! Kutuma (Modified by Neulinc: new file): the Windows account names on a receipt.
//!
//! Each side signs a note naming the accounts it was told, bound to its own
//! statement. Older versions reject unknown fields in a statement and in a
//! receipt file, so the notes travel in `soloReason`, the one free text of the
//! file. A note can therefore be removed without breaking the receipt.
//!
//! An account name is what a device reports about itself. Nothing verifies it.

use super::{open, sign_bytes, verify_bytes, Envelope, ReceiptError, Result, Role};
use base64::engine::general_purpose::STANDARD;
use base64::Engine;
use serde::{Deserialize, Serialize};

const SIGNING_PREFIX: &[u8] = b"kutuma-accounts-v1\0";
const PACKED_PREFIX: &str = "kutuma-accounts:";
const VERSION: u32 = 1;
pub const MAX_ACCOUNT_NAME: usize = 256;
const MAX_NOTE_BYTES: usize = 8 * 1024;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct AccountNote {
    pub version: u32,
    pub role: Role,
    pub transfer_id: String,
    pub sender_id: String,
    pub receiver_id: String,
    /// The SHA-256 of the statement bytes the note belongs to.
    pub statement_sha256: String,
    pub sender_account: Option<String>,
    pub receiver_account: Option<String>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SignedNote {
    pub note: String,
    pub signature: String,
}

#[derive(Serialize, Deserialize)]
struct Packed {
    reason: Option<String>,
    notes: Vec<SignedNote>,
}

/// On the wire a note rides along with a statement envelope: the envelope without it. Any other unknown field
/// is still rejected.
pub(super) fn without_note(message: &str) -> Result<Envelope> {
    #[derive(Deserialize)]
    #[serde(deny_unknown_fields)]
    struct Wire {
        statement: String,
        alg: String,
        certificate: String,
        signature: String,
        #[serde(default, rename = "accountNote")]
        _account_note: Option<SignedNote>,
    }
    let wire: Wire =
        serde_json::from_str(message).map_err(|_| ReceiptError::Invalid("envelope"))?;
    Ok(Envelope {
        statement: wire.statement,
        alg: wire.alg,
        certificate: wire.certificate,
        signature: wire.signature,
    })
}

fn statement_sha256(envelope: &Envelope) -> Result<String> {
    let bytes = STANDARD
        .decode(&envelope.statement)
        .map_err(|_| ReceiptError::Invalid("statement encoding"))?;
    let digest = ring::digest::digest(&ring::digest::SHA256, &bytes);
    Ok(crate::crypto::hash::to_hex(digest.as_ref()))
}

fn valid_name(name: &Option<String>) -> bool {
    name.as_deref()
        .is_none_or(|n| !n.is_empty() && n.chars().count() <= MAX_ACCOUNT_NAME)
}

/// Signs the accounts for this device's own statement `envelope`.
pub fn sign_note(
    envelope: &Envelope,
    sender_account: Option<String>,
    receiver_account: Option<String>,
    private_key_pem: &str,
) -> Result<SignedNote> {
    if !valid_name(&sender_account) || !valid_name(&receiver_account) {
        return Err(ReceiptError::Invalid("account name"));
    }
    let (statement, _) = open(envelope)?;
    let note = serde_json::to_string(&AccountNote {
        version: VERSION,
        role: statement.role,
        transfer_id: statement.transfer_id,
        sender_id: statement.sender_id,
        receiver_id: statement.receiver_id,
        statement_sha256: statement_sha256(envelope)?,
        sender_account,
        receiver_account,
    })
    .map_err(|_| ReceiptError::Invalid("account note"))?;
    let signature = sign_bytes(SIGNING_PREFIX, note.as_bytes(), private_key_pem)?;
    let signed = SignedNote {
        note: STANDARD.encode(&note),
        signature: STANDARD.encode(signature),
    };
    // Signed with another key than the statement's, the note would be worthless.
    open_note(&signed, envelope)?;
    Ok(signed)
}

/// The note, if it is signed by the device of `envelope` and belongs to its statement.
pub fn open_note(signed: &SignedNote, envelope: &Envelope) -> Result<AccountNote> {
    if signed.note.len() > MAX_NOTE_BYTES {
        return Err(ReceiptError::Invalid("account note too large"));
    }
    let bytes = STANDARD
        .decode(&signed.note)
        .map_err(|_| ReceiptError::Invalid("account note encoding"))?;
    let note: AccountNote =
        serde_json::from_slice(&bytes).map_err(|_| ReceiptError::Invalid("account note"))?;
    let (statement, signature_ok) = open(envelope)?;
    if !signature_ok {
        return Err(ReceiptError::Signature);
    }
    verify_bytes(
        SIGNING_PREFIX,
        &bytes,
        &envelope.certificate,
        &signed.signature,
    )?;
    if note.version != VERSION
        || note.role != statement.role
        || note.transfer_id != statement.transfer_id
        || note.sender_id != statement.sender_id
        || note.receiver_id != statement.receiver_id
        || note.statement_sha256 != statement_sha256(envelope)?
        || !valid_name(&note.sender_account)
        || !valid_name(&note.receiver_account)
    {
        return Err(ReceiptError::Invalid(
            "account note is about another receipt",
        ));
    }
    Ok(note)
}

/// What the accounts of a receipt file say.
#[derive(Default)]
pub(super) struct Accounts {
    pub reason: Option<String>,
    /// The different names reported for each side, the owner's own first.
    pub sender: Vec<String>,
    pub receiver: Vec<String>,
    /// A note does not belong to this receipt or was altered. It is not shown.
    pub invalid: bool,
}

pub(super) fn read(solo_reason: Option<String>, envelopes: &[Envelope]) -> Accounts {
    let mut accounts = Accounts::default();
    let Some(packed) = solo_reason
        .as_deref()
        .and_then(|r| r.strip_prefix(PACKED_PREFIX))
    else {
        accounts.reason = solo_reason;
        return accounts;
    };
    let Ok(packed) = serde_json::from_str::<Packed>(packed) else {
        accounts.invalid = true;
        return accounts;
    };
    accounts.reason = packed.reason;
    accounts.invalid = packed.notes.len() > envelopes.len();

    let mut notes: Vec<AccountNote> = Vec::new();
    for signed in packed.notes.iter().take(2) {
        match envelopes.iter().find_map(|e| open_note(signed, e).ok()) {
            Some(note) if notes.iter().all(|n| n.role != note.role) => notes.push(note),
            _ => accounts.invalid = true,
        }
    }
    let claims = |own: Role, name: fn(&AccountNote) -> &Option<String>| {
        let mut ordered: Vec<&AccountNote> = notes.iter().collect();
        ordered.sort_by_key(|n| n.role != own);
        let mut names: Vec<String> = ordered.iter().filter_map(|n| name(n).clone()).collect();
        names.dedup();
        names
    };
    accounts.sender = claims(Role::Sender, |n| &n.sender_account);
    accounts.receiver = claims(Role::Receiver, |n| &n.receiver_account);
    accounts
}
