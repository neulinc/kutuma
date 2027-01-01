//! Kutuma (Modified by Neulinc: new file): which sessions may exchange a receipt.

use std::collections::HashMap;
use std::time::{Duration, Instant};

/// How long after the last activity of a session a receipt is accepted.
const TTL: Duration = Duration::from_secs(10 * 60);

pub(crate) struct ReceiptSlot {
    /// The fingerprint of the certificate that opened the session.
    sender_fingerprint: String,
    last_activity: Instant,
    used: bool,
    /// The ID the statements are about: the session ID, or that of the first session of a resumed transfer.
    transfer_id: String,
}

#[derive(Default)]
pub(crate) struct ReceiptSlots(HashMap<String, ReceiptSlot>);

impl ReceiptSlots {
    pub(crate) fn open(&mut self, session_id: String, sender_fingerprint: String, transfer_id: String) {
        self.0.retain(|_, slot| slot.last_activity.elapsed() < TTL);
        self.0.insert(
            session_id,
            ReceiptSlot {
                sender_fingerprint,
                last_activity: Instant::now(),
                used: false,
                transfer_id,
            },
        );
    }

    pub(crate) fn touch(&mut self, session_id: &str) {
        if let Some(slot) = self.0.get_mut(session_id) {
            slot.last_activity = Instant::now();
        }
    }

    /// Succeeds at most once per session, and only for the certificate that
    /// opened it. Returns the transfer ID the statements must name.
    pub(crate) fn take(&mut self, session_id: &str, fingerprint: &str) -> Option<String> {
        match self.0.get_mut(session_id) {
            Some(slot)
                if !slot.used
                    && slot.sender_fingerprint == fingerprint
                    && slot.last_activity.elapsed() < TTL =>
            {
                slot.used = true;
                Some(slot.transfer_id.clone())
            }
            _ => None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_sender_of_the_session_once() {
        let mut slots = ReceiptSlots::default();
        slots.open("s".into(), "A".into(), "first".into());
        assert_eq!(slots.take("s", "B"), None);
        assert_eq!(slots.take("t", "A"), None);
        assert_eq!(slots.take("s", "A"), Some("first".to_string()));
        assert_eq!(slots.take("s", "A"), None);
    }
}
