use owllet_core::{
    decode_stellar_account_id as account, decode_stellar_destination,
    transactions::{
        stellar::{StellarAsset, StellarOperationIntent as Operation, StellarTransactionIntent},
        stellar_memo::{parse_stellar_memo, StellarMemoType},
    },
    StellarNetwork,
};

pub(crate) fn decimal<T: std::str::FromStr>(text: &str) -> Result<T, String> {
    if text.is_empty()
        || (text.len() > 1 && text.starts_with('0'))
        || !text.bytes().all(|b| b.is_ascii_digit())
    {
        return Err("Invalid Stellar unsigned decimal".into());
    }
    text.parse()
        .map_err(|_| "Stellar value out of range".into())
}
pub enum StellarNetworkDto {
    Pubnet,
    Testnet,
}
pub enum StellarMemoKindDto {
    None,
    Text,
    Id,
    Hash,
    ReturnHash,
}
pub struct StellarIssuedDto {
    pub code: String,
    pub issuer: String,
}
impl StellarIssuedDto {
    fn asset(self) -> Result<StellarAsset, String> {
        Ok(StellarAsset::Issued {
            code: self.code,
            issuer: account(&self.issuer)?,
        })
    }
}
pub enum StellarOperationKindDto {
    Payment,
    CreateAccount,
    ChangeTrust,
    PathPaymentStrictSend,
}
pub struct StellarOperationDto {
    pub kind: StellarOperationKindDto,
    pub destination: Option<String>,
    pub asset: Option<StellarIssuedDto>,
    /// Payment amount, starting balance, trust limit, or strict-send amount, in 10^-7 units.
    pub units: String,
    pub dest_asset: Option<StellarIssuedDto>,
    pub dest_min: Option<String>,
    pub path: Vec<StellarIssuedDto>,
}
pub struct StellarIntentDto {
    pub network: StellarNetworkDto,
    pub source: String,
    pub sequence: String,
    pub fee_per_operation: String,
    pub confirmed_max_fee: String,
    pub max_time: String,
    pub memo_kind: StellarMemoKindDto,
    pub memo_value: String,
    pub operation: StellarOperationDto,
}
pub struct SignedStellarDto {
    pub envelope: Vec<u8>,
    pub hash_hex: String,
}

impl StellarIntentDto {
    pub(crate) fn into_core(self) -> Result<StellarTransactionIntent, String> {
        let kind = match self.memo_kind {
            StellarMemoKindDto::None => StellarMemoType::None,
            StellarMemoKindDto::Text => StellarMemoType::Text,
            StellarMemoKindDto::Id => StellarMemoType::Id,
            StellarMemoKindDto::Hash => StellarMemoType::Hash,
            StellarMemoKindDto::ReturnHash => StellarMemoType::Return,
        };
        let op = self.operation;
        let units = decimal(&op.units)?;
        let operation = match (op.kind, op.destination, op.asset) {
            (StellarOperationKindDto::Payment, Some(dest), asset) => Operation::Payment {
                destination: decode_stellar_destination(&dest)?,
                asset: asset
                    .map(StellarIssuedDto::asset)
                    .transpose()?
                    .unwrap_or(StellarAsset::Native),
                amount: units,
            },
            (StellarOperationKindDto::CreateAccount, Some(dest), None) => {
                Operation::CreateAccount {
                    destination: account(&dest)?,
                    starting_balance: units,
                }
            }
            (StellarOperationKindDto::ChangeTrust, None, Some(asset)) => Operation::ChangeTrust {
                asset: asset.asset()?,
                limit: units,
            },
            (StellarOperationKindDto::PathPaymentStrictSend, Some(dest), send_asset) => {
                let dest_min = op
                    .dest_min
                    .as_deref()
                    .ok_or_else(|| "Missing dest_min for PathPaymentStrictSend".to_string())?;
                let path = op
                    .path
                    .into_iter()
                    .map(StellarIssuedDto::asset)
                    .collect::<Result<Vec<_>, _>>()?;
                Operation::PathPaymentStrictSend {
                    send_asset: send_asset
                        .map(StellarIssuedDto::asset)
                        .transpose()?
                        .unwrap_or(StellarAsset::Native),
                    send_amount: units,
                    destination: decode_stellar_destination(&dest)?,
                    dest_asset: op
                        .dest_asset
                        .map(StellarIssuedDto::asset)
                        .transpose()?
                        .unwrap_or(StellarAsset::Native),
                    dest_min: decimal(dest_min)?,
                    path,
                }
            }
            _ => return Err("Invalid Stellar operation fields".into()),
        };
        Ok(StellarTransactionIntent {
            network: match self.network {
                StellarNetworkDto::Pubnet => StellarNetwork::Pubnet,
                StellarNetworkDto::Testnet => StellarNetwork::Testnet,
            },
            source: account(&self.source)?,
            sequence: decimal(&self.sequence)?,
            fee_per_operation: decimal(&self.fee_per_operation)?,
            confirmed_max_fee: decimal(&self.confirmed_max_fee)?,
            max_time: decimal(&self.max_time)?,
            memo: parse_stellar_memo(kind, &self.memo_value)?,
            operation,
        })
    }
}

/// Recheck persisted bytes against the journal before any relay. A journal
/// stores the confirmed hash (which commits to the fee), not the original quote.
pub fn verify_stellar_journal_entry(
    mut intent: StellarIntentDto,
    envelope: Vec<u8>,
    expected_hash: String,
) -> Result<String, String> {
    use owllet_core::transactions::{
        stellar_envelope::decode_stellar_envelope, stellar_payload::stellar_transaction_hash,
        stellar_verify::verify_stellar_envelope,
    };
    let decoded = decode_stellar_envelope(&envelope)?;
    let network = match &intent.network {
        StellarNetworkDto::Pubnet => StellarNetwork::Pubnet,
        StellarNetworkDto::Testnet => StellarNetwork::Testnet,
    };
    let hash = hex::encode(stellar_transaction_hash(network, &decoded.tx)?);
    if hash != expected_hash {
        return Err("Stellar journal hash mismatch".into());
    }
    intent.fee_per_operation = decoded.tx.fee.to_string();
    intent.confirmed_max_fee = decoded.tx.fee.to_string();
    verify_stellar_envelope(&decoded, &intent.into_core()?)
        .map_err(|_| "Stellar journal verification failed".to_string())?;
    Ok(hash)
}
