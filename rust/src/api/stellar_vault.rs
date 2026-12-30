use super::stellar_signing_account::RustStellarSigningAccount;
use owllet_core::{decode_stellar_account_id, encode_stellar_account_id, stellar_vault};
use zeroize::Zeroizing;

pub struct SealedStellarAccountDto {
    pub address: String,
    pub encrypted_vault: String,
}
fn key(bytes: &[u8]) -> Result<&[u8; 32], String> {
    bytes
        .try_into()
        .map_err(|_| "Invalid Stellar wrapping key length".into())
}

pub fn seal_stellar_seed_account(
    seed: Vec<u8>,
    index: u32,
    wrapping_key: Vec<u8>,
) -> Result<SealedStellarAccountDto, String> {
    let seed = Zeroizing::new(seed);
    let wrapping_key = Zeroizing::new(wrapping_key);
    let (id, encrypted_vault) = stellar_vault::seal_stellar_seed_account(
        &seed,
        index,
        key(&wrapping_key)?,
        &rand::random(),
    )
    .map_err(|e| e.to_string())?;
    Ok(SealedStellarAccountDto {
        address: encode_stellar_account_id(&id),
        encrypted_vault,
    })
}

/// Validates and seals an imported Stellar `S...` secret seed into a v1 vault.
pub fn seal_stellar_secret_seed(
    secret_seed: String,
    wrapping_key: Vec<u8>,
) -> Result<SealedStellarAccountDto, String> {
    let secret_seed = Zeroizing::new(secret_seed);
    let wrapping_key = Zeroizing::new(wrapping_key);
    let (id, encrypted_vault) = stellar_vault::seal_stellar_secret_seed(
        secret_seed.trim(),
        key(&wrapping_key)?,
        &rand::random(),
    )
    .map_err(|e| e.to_string())?;
    Ok(SealedStellarAccountDto {
        address: encode_stellar_account_id(&id),
        encrypted_vault,
    })
}
pub fn open_stellar_vault(
    address: String,
    encrypted_vault: String,
    wrapping_key: Vec<u8>,
) -> Result<RustStellarSigningAccount, String> {
    let wrapping_key = Zeroizing::new(wrapping_key);
    let (session, handle) = stellar_vault::open_stellar_account_vault(
        &decode_stellar_account_id(&address)?,
        &encrypted_vault,
        key(&wrapping_key)?,
    )
    .map_err(|e| e.to_string())?;
    Ok(RustStellarSigningAccount::from_custody(session, handle))
}

/// Explicit authenticated recovery only. Never log the returned secret.
pub fn export_stellar_vault_secret(
    address: String,
    encrypted_vault: String,
    wrapping_key: Vec<u8>,
) -> Result<String, String> {
    let wrapping_key = Zeroizing::new(wrapping_key);
    let secret = stellar_vault::export_stellar_account_secret(
        &decode_stellar_account_id(&address)?,
        &encrypted_vault,
        key(&wrapping_key)?,
    )
    .map_err(|e| e.to_string())?;
    Ok(secret.to_string())
}
