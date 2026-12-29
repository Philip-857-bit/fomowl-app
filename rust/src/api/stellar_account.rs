use owllet_core as core_sdk;
use zeroize::Zeroizing;

pub struct StellarDestinationDto {
    pub base: String,
    pub muxed_id: Option<String>,
}

pub fn derive_stellar_address(seed: Vec<u8>, index: u32) -> Result<String, String> {
    let seed = Zeroizing::new(seed);
    core_sdk::derive_stellar_account_from_seed(&seed, index)
        .map(|id| core_sdk::encode_stellar_account_id(&id))
}

pub fn stellar_destination(address: String) -> Result<StellarDestinationDto, String> {
    let dest = core_sdk::decode_stellar_destination(&address)?;
    Ok(StellarDestinationDto {
        base: core_sdk::encode_stellar_account_id(&dest.base),
        muxed_id: dest.muxed_id.map(|id| id.to_string()),
    })
}

pub fn stellar_muxed_address(base: String, id: String) -> Result<String, String> {
    Ok(core_sdk::encode_stellar_muxed_account(
        &core_sdk::decode_stellar_account_id(&base)?,
        super::stellar_transaction::decimal(&id)?,
    ))
}
