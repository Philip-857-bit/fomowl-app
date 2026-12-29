use argon2::{Argon2, Params};
use base64::{engine::general_purpose, Engine as _};
use zeroize::Zeroizing;

/// Derive passcode hash using Argon2id
pub fn derive_passcode_hash_argon2(
    passcode: String,
    salt_base64: String,
    iterations: u32,
    memory_power_of_2: u32,
) -> Result<String, String> {
    let passcode = Zeroizing::new(passcode);

    // Decode salt
    let salt_bytes = general_purpose::STANDARD
        .decode(&salt_base64)
        .map_err(|e| format!("Failed to decode salt: {}", e))?;

    // Configure Argon2id
    let memory_kib = 1u32
        .checked_shl(memory_power_of_2)
        .ok_or_else(|| "Invalid Argon2 memory parameter".to_string())?;
    let params = Params::new(memory_kib, iterations, 1, Some(32))
        .map_err(|e| format!("Invalid Argon2 parameters: {}", e))?;

    let argon2 = Argon2::new(argon2::Algorithm::Argon2id, argon2::Version::V0x13, params);

    // Hash the passcode into a 32-byte digest matching the previous PHC hash output
    let mut hash_bytes = Zeroizing::new([0u8; 32]);
    argon2
        .hash_password_into(passcode.as_bytes(), &salt_bytes, &mut *hash_bytes)
        .map_err(|e| format!("Argon2 hashing failed: {}", e))?;

    // Return as Base64 encoded string to match the Dart implementation
    Ok(general_purpose::STANDARD.encode(*hash_bytes))
}
