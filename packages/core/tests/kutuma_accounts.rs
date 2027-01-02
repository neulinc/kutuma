//! Kutuma (Modified by Neulinc: new file): Windows account notes on receipts,
//! and what a version without them makes of such a file.
#![cfg(feature = "full")]

use localsend::crypto::cert::{generate_self_signed, SelfSignedCert};
use localsend::receipt::accounts::{self, SignedNote};
use localsend::receipt::{self, Envelope};
use serde_json::{json, Value};

/// What the frozen checker expects to find in its own crate.
mod crypto {
    pub mod cert {
        pub use localsend::crypto::cert::fingerprint_from_cert_der;
    }
}

#[allow(dead_code)]
#[path = "fixtures/receipt_v031.rs"]
mod receipt_v031;

const HASH: &str = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";

struct Pair {
    sender: SelfSignedCert,
    receiver: SelfSignedCert,
}

impl Pair {
    fn new() -> Pair {
        Pair {
            sender: generate_self_signed().unwrap(),
            receiver: generate_self_signed().unwrap(),
        }
    }

    fn statement(&self, role: &str, transfer: &str) -> Envelope {
        let json = json!({
            "version": 1,
            "role": role,
            "transferId": transfer,
            "senderId": self.sender.fingerprint,
            "receiverId": self.receiver.fingerprint,
            "senderName": "A",
            "receiverName": "B",
            "startedAt": "2027-01-01T10:00:00+00:00",
            "finishedAt": "2027-01-01T10:00:01+00:00",
            "acceptedBy": (role == "receiver").then_some("person"),
            "result": "complete",
            "files": [{ "id": "f", "name": "a.txt", "size": 1, "sha256": HASH, "status": "done" }],
        })
        .to_string();
        let by = if role == "sender" {
            &self.sender
        } else {
            &self.receiver
        };
        receipt::sign(&json, &by.private_key_pem, &by.certificate_pem).unwrap()
    }
}

fn note(
    envelope: &Envelope,
    by: &SelfSignedCert,
    sender: Option<&str>,
    receiver: Option<&str>,
) -> SignedNote {
    accounts::sign_note(
        envelope,
        sender.map(String::from),
        receiver.map(String::from),
        &by.private_key_pem,
    )
    .unwrap()
}

fn file(statements: &[&Envelope], reason: Option<&str>, notes: &[&SignedNote]) -> String {
    let solo_reason = match notes.is_empty() {
        true => reason.map(String::from),
        false => Some(format!(
            "kutuma-accounts:{}",
            json!({ "reason": reason, "notes": notes })
        )),
    };
    json!({ "format": "neusend-receipt", "version": 1, "soloReason": solo_reason, "statements": statements })
        .to_string()
}

fn check(file: &str) -> Value {
    serde_json::to_value(receipt::check(file).unwrap()).unwrap()
}

/// A receipt where both sides signed a statement and a note.
fn full() -> (Pair, [Envelope; 2], [SignedNote; 2]) {
    let pair = Pair::new();
    let sent = pair.statement("sender", "t");
    let received = pair.statement("receiver", "t");
    let notes = [
        note(&sent, &pair.sender, Some("PC1\\ann"), Some("CORP\\bo")),
        note(&received, &pair.receiver, Some("PC1\\ann"), Some("CORP\\bo")),
    ];
    (pair, [sent, received], notes)
}

#[test]
fn both_accounts_are_shown() {
    let (_, [sent, received], [a, b]) = full();
    let verdict = check(&file(&[&sent, &received], None, &[&a, &b]));
    assert_eq!(verdict["signedByBoth"], true);
    assert_eq!(verdict["senderAccounts"], json!(["PC1\\ann"]));
    assert_eq!(verdict["receiverAccounts"], json!(["CORP\\bo"]));
    assert_eq!(verdict["accountNoteInvalid"], false);
    assert_eq!(verdict["soloReason"], Value::Null);
}

#[test]
fn the_records_may_disagree_and_both_names_are_kept() {
    let (pair, [sent, received], [a, _]) = full();
    let other = note(
        &received,
        &pair.receiver,
        Some("PC1\\ann"),
        Some("CORP\\bob"),
    );
    let verdict = check(&file(&[&sent, &received], None, &[&a, &other]));
    // The owner's own word comes first.
    assert_eq!(verdict["receiverAccounts"], json!(["CORP\\bob", "CORP\\bo"]));
}

#[test]
fn an_altered_or_moved_note_is_not_shown() {
    let (pair, [sent, received], [a, _]) = full();

    let mut altered = a.clone();
    altered.signature = note(&sent, &pair.sender, Some("X\\y"), None).signature;
    let elsewhere = pair.statement("sender", "other transfer");
    let moved = note(&elsewhere, &pair.sender, Some("X\\y"), None);

    for bad in [altered, moved] {
        let verdict = check(&file(&[&sent, &received], None, &[&bad]));
        assert_eq!(verdict["accountNoteInvalid"], true);
        assert_eq!(verdict["senderAccounts"], json!([]));
        // The receipt itself is untouched.
        assert_eq!(verdict["signedByBoth"], true);
    }
}

#[test]
fn a_note_cannot_be_signed_for_another_device() {
    let pair = Pair::new();
    let sent = pair.statement("sender", "t");
    assert!(accounts::sign_note(
        &sent,
        Some("X\\y".into()),
        None,
        &pair.receiver.private_key_pem
    )
    .is_err());
}

#[test]
fn removing_the_notes_goes_unnoticed() {
    // The limit documented in the README: a missing account proves nothing.
    let (_, [sent, received], _) = full();
    let verdict = check(&file(&[&sent, &received], None, &[]));
    assert_eq!(verdict["signedByBoth"], true);
    assert_eq!(verdict["senderAccounts"], json!([]));
    assert_eq!(verdict["accountNoteInvalid"], false);
}

#[test]
fn the_reason_for_one_signature_survives() {
    let pair = Pair::new();
    let sent = pair.statement("sender", "t");
    let a = note(&sent, &pair.sender, Some("PC1\\ann"), None);
    let verdict = check(&file(&[&sent], Some("peerUnsupported"), &[&a]));
    assert_eq!(verdict["soloReason"], "peerUnsupported");
    assert_eq!(verdict["senderAccounts"], json!(["PC1\\ann"]));
}

#[test]
fn version_0_3_1_checks_receipts_with_accounts() {
    let (_, [sent, received], [a, b]) = full();
    for content in [
        file(&[&sent, &received], None, &[&a, &b]),
        file(&[&sent], Some("exchangeFailed"), &[&a]),
    ] {
        let old = receipt_v031::check(&content).unwrap();
        assert!(!old.broken);
        assert_eq!(
            old.signed_by_both,
            check(&content)["signedByBoth"].as_bool().unwrap()
        );
    }
}

#[test]
fn a_note_may_ride_along_with_a_statement_on_the_wire() {
    let (pair, [sent, _], [a, _]) = full();
    let expected = receipt::PeerExpectation {
        peer_id: &pair.sender.fingerprint,
        own_id: &pair.receiver.fingerprint,
        peer_role: receipt::Role::Sender,
        transfer_id: "t",
    };
    let mut wire = serde_json::to_value(&sent).unwrap();
    wire["accountNote"] = serde_json::to_value(&a).unwrap();
    assert!(receipt::accept_peer(&wire.to_string(), &expected).is_ok());
    wire["somethingElse"] = json!(1);
    assert!(receipt::accept_peer(&wire.to_string(), &expected).is_err());
}
