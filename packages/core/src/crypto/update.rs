//! Added by Neulinc: checks the signature of a Kutuma installer before the app runs it.

use ed25519_dalek::pkcs8::DecodePublicKey;
use ed25519_dalek::{Signature, VerifyingKey};

/// Fails unless `signature` is the Ed25519 signature of `message` for the public key (SPKI DER).
pub fn verify_update_signature(
    public_key_der: &[u8],
    message: &[u8],
    signature: &[u8],
) -> anyhow::Result<()> {
    let key = VerifyingKey::from_public_key_der(public_key_der)?;
    key.verify_strict(message, &Signature::from_slice(signature)?)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    // Made with OpenSSL (`genpkey -algorithm ed25519`, `pkeyutl -sign -rawin`), as the release script does.
    const PUBLIC_KEY: &str = "302a300506032b6570032100134800dda7009edb654cec3d74fa7431b776769148ca9e3d09a3bc52ece7c5ae";
    const SIGNATURE: &str = "19c87aa5857a746382b8902bddd76d6937b5e79664a5a2e85559e0e9963825ea260f0a1924d5a4a46b8a47495b39d9e5bb1961b6fcb315e50eeb54f4dd772a0b";
    const MESSAGE: &[u8] = b"kutuma-update-v1\ntest\n";

    fn hex(text: &str) -> Vec<u8> {
        (0..text.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&text[i..i + 2], 16).unwrap())
            .collect()
    }

    #[test]
    fn accepts_an_openssl_signature() {
        verify_update_signature(&hex(PUBLIC_KEY), MESSAGE, &hex(SIGNATURE)).unwrap();
    }

    #[test]
    fn rejects_a_changed_message_signature_or_missing_signature() {
        let key = hex(PUBLIC_KEY);
        let mut signature = hex(SIGNATURE);
        assert!(verify_update_signature(&key, b"kutuma-update-v1\nTest\n", &signature).is_err());
        signature[0] ^= 1;
        assert!(verify_update_signature(&key, MESSAGE, &signature).is_err());
        assert!(verify_update_signature(&key, MESSAGE, &[]).is_err());
    }
}
