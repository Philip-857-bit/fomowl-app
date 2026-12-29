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
}
