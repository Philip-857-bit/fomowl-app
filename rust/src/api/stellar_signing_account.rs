use super::stellar_envelope::{policy_into_core, StellarEnvelopePolicyDto};
use super::stellar_transaction::{decimal, SignedStellarDto, StellarIntentDto};
use flutter_rust_bridge::frb;
use owllet_core::stellar_session::{
    StellarAccountHandle, StellarSigningError, StellarSigningSession,
};

#[frb(opaque)]
pub struct RustStellarSigningAccount {
    session: StellarSigningSession,
    handle: StellarAccountHandle,
}
impl std::fmt::Debug for RustStellarSigningAccount {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("RustStellarSigningAccount(opaque)")
    }
}
impl Drop for RustStellarSigningAccount {
    fn drop(&mut self) {
        self.session.lock();
    }
}
impl RustStellarSigningAccount {
    pub(crate) fn from_custody(
        session: StellarSigningSession,
        handle: StellarAccountHandle,
    ) -> Self {
        Self { session, handle }
    }
    pub fn lock(&mut self) {
        self.session.lock();
    }
    pub fn sign_transaction(
        &self,
        intent: StellarIntentDto,
        refreshed_sequence: String,
        ledger_close_time: String,
    ) -> Result<SignedStellarDto, String> {
        let signed = self
            .session
            .sign_transaction(
                &self.handle,
                &intent.into_core()?,
                decimal(&refreshed_sequence)?,
                decimal(&ledger_close_time)?,
            )
            .map_err(|e| match e {
                StellarSigningError::Session(_) => "Stellar session unavailable".into(),
                StellarSigningError::Mismatch(m) => format!("Stellar mismatch: {m:?}"),
            })?;
        Ok(SignedStellarDto {
            envelope: signed.envelope,
            hash_hex: hex::encode(signed.hash),
        })
    }
    pub fn sign_inspected_envelope_xdr(
        &self,
        envelope_xdr: Vec<u8>,
        expected_hash_hex: String,
        policy: StellarEnvelopePolicyDto,
    ) -> Result<SignedStellarDto, String> {
        let hash_bytes = hex::decode(expected_hash_hex.trim())
            .map_err(|_| "Invalid expected_hash_hex".to_string())?;
        let expected_hash: [u8; 32] = hash_bytes
            .try_into()
            .map_err(|_| "expected_hash_hex must decode to 32 bytes".to_string())?;
        let core_policy = policy_into_core(policy)?;
        let signed = self
            .session
            .sign_inspected_envelope_xdr(&self.handle, &envelope_xdr, &expected_hash, &core_policy)
            .map_err(|e| match e {
                StellarSigningError::Session(_) => "Stellar session unavailable".into(),
                StellarSigningError::Mismatch(m) => format!("Stellar mismatch: {m:?}"),
            })?;
        Ok(SignedStellarDto {
            envelope: signed.envelope,
            hash_hex: hex::encode(signed.hash),
        })
    }
    /// Signs a domain-separated UTF-8 wallet backend auth challenge.
    /// Returns the 64-byte Ed25519 signature encoded as lowercase hex.
    pub fn sign_auth_challenge(&self, message: String) -> Result<String, String> {
        let sig = self
            .session
            .sign_auth_challenge(&self.handle, message.as_bytes())?;
        Ok(hex::encode(sig))
    }
}
