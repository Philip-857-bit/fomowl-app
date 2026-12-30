//! FRB bindings for imported single-key compressed WIF Bitcoin (P2WPKH) accounts.
use super::bitcoin_account::BitcoinNetworkDto;
use super::bitcoin_transaction::{BitcoinRecipientDto, SignedBitcoinTransactionDto};
use flutter_rust_bridge::frb;
use owllet_core::accounts::bitcoin_single_key::{
    bitcoin_single_key_script_pubkey_hex, BitcoinSingleKeyAccount,
};
use owllet_core::bitcoin_single_key_vault::{
    export_bitcoin_single_key_wif as core_export_wif,
    open_bitcoin_single_key_vault as core_open_vault, seal_bitcoin_wif_vault as core_seal_wif,
    BitcoinSingleKeyHandle, BitcoinSingleKeySession,
};
use owllet_core::transactions::bitcoin::BitcoinRecipient;
use owllet_core::transactions::bitcoin_single_key::{
    plan_bitcoin_single_key_transaction, verify_signed_bitcoin_single_key_transaction,
    BitcoinSingleKeyTransactionPlan, BitcoinSingleKeyUtxo,
};
use std::fmt;
use zeroize::Zeroizing;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BitcoinSingleKeyAccountDto {
    pub network: BitcoinNetworkDto,
    pub address: String,
    pub public_key_hex: String,
}

impl BitcoinSingleKeyAccountDto {
    pub(crate) fn core(&self) -> BitcoinSingleKeyAccount {
        BitcoinSingleKeyAccount::new(
            self.network.core(),
            self.address.clone(),
            self.public_key_hex.clone(),
        )
    }
    pub(crate) fn from_core(value: BitcoinSingleKeyAccount) -> Result<Self, String> {
        let network = match value.network {
            owllet_core::BitcoinNetwork::Mainnet => BitcoinNetworkDto::Mainnet,
            owllet_core::BitcoinNetwork::Testnet4 => BitcoinNetworkDto::Testnet4,
            _ => return Err("Unsupported Bitcoin product network".into()),
        };
        Ok(Self {
            network,
            address: value.address,
            public_key_hex: value.public_key_hex,
        })
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SealedBitcoinSingleKeyDto {
    pub account: BitcoinSingleKeyAccountDto,
    pub encrypted_vault: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BitcoinSingleKeyUtxoDto {
    pub txid: String,
    pub vout: u32,
    pub value_sat: u64,
    pub script_pubkey_hex: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BitcoinSingleKeyPlanDto {
    pub account: BitcoinSingleKeyAccountDto,
    pub unsigned_tx_hex: String,
    pub selected_utxos: Vec<BitcoinSingleKeyUtxoDto>,
    pub recipients: Vec<BitcoinRecipientDto>,
    pub rbf: bool,
    pub fee_rate_sat_vb: u64,
    pub recipient_total_sat: u64,
    pub change_sat: u64,
    pub fee_sat: u64,
    pub estimated_vbytes: u64,
}

impl BitcoinSingleKeyPlanDto {
    fn core(&self) -> BitcoinSingleKeyTransactionPlan {
        BitcoinSingleKeyTransactionPlan {
            account: self.account.core(),
            unsigned_tx_hex: self.unsigned_tx_hex.clone(),
            selected_utxos: self
                .selected_utxos
                .iter()
                .map(|u| BitcoinSingleKeyUtxo {
                    txid: u.txid.clone(),
                    vout: u.vout,
                    value_sat: u.value_sat,
                    script_pubkey_hex: u.script_pubkey_hex.clone(),
                })
                .collect(),
            recipients: self
                .recipients
                .iter()
                .map(|r| BitcoinRecipient {
                    address: r.address.clone(),
                    amount_sat: r.amount_sat,
                })
                .collect(),
            rbf: self.rbf,
            fee_rate_sat_vb: self.fee_rate_sat_vb,
            recipient_total_sat: self.recipient_total_sat,
            change_sat: self.change_sat,
            fee_sat: self.fee_sat,
            estimated_vbytes: self.estimated_vbytes,
        }
    }
    fn from_core(value: BitcoinSingleKeyTransactionPlan) -> Result<Self, String> {
        Ok(Self {
            account: BitcoinSingleKeyAccountDto::from_core(value.account)?,
            unsigned_tx_hex: value.unsigned_tx_hex,
            selected_utxos: value
                .selected_utxos
                .into_iter()
                .map(|u| BitcoinSingleKeyUtxoDto {
                    txid: u.txid,
                    vout: u.vout,
                    value_sat: u.value_sat,
                    script_pubkey_hex: u.script_pubkey_hex,
                })
                .collect(),
            recipients: value
                .recipients
                .into_iter()
                .map(|r| BitcoinRecipientDto {
                    address: r.address,
                    amount_sat: r.amount_sat,
                })
                .collect(),
            rbf: value.rbf,
            fee_rate_sat_vb: value.fee_rate_sat_vb,
            recipient_total_sat: value.recipient_total_sat,
            change_sat: value.change_sat,
            fee_sat: value.fee_sat,
            estimated_vbytes: value.estimated_vbytes,
        })
    }
}

#[frb(opaque)]
pub struct RustBitcoinSingleKeySigner {
    session: BitcoinSingleKeySession,
    handle: BitcoinSingleKeyHandle,
}

impl fmt::Debug for RustBitcoinSingleKeySigner {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("RustBitcoinSingleKeySigner(opaque)")
    }
}

impl Drop for RustBitcoinSingleKeySigner {
    fn drop(&mut self) {
        self.session.lock();
    }
}

impl RustBitcoinSingleKeySigner {
    pub fn account_info(&self) -> Result<BitcoinSingleKeyAccountDto, String> {
        BitcoinSingleKeyAccountDto::from_core(self.session.account_info(&self.handle)?)
    }
    pub fn sign_transaction(
        &self,
        plan: BitcoinSingleKeyPlanDto,
    ) -> Result<SignedBitcoinTransactionDto, String> {
        self.session
            .sign_transaction(&self.handle, &plan.core())
            .map(SignedBitcoinTransactionDto::from_core)
    }
    pub fn sign_auth_challenge(&self, message: String) -> Result<String, String> {
        let sig = self
            .session
            .sign_auth_challenge(&self.handle, message.as_bytes())?;
        Ok(hex::encode(sig))
    }
    pub fn close(&mut self) {
        self.session.lock();
    }
}

fn key_bytes(bytes: &[u8]) -> Result<&[u8; 32], String> {
    bytes
        .try_into()
        .map_err(|_| "Bitcoin vault wrapping key must contain exactly 32 bytes".into())
}

pub fn seal_bitcoin_wif(
    wif: String,
    network: BitcoinNetworkDto,
    wrapping_key: Vec<u8>,
) -> Result<SealedBitcoinSingleKeyDto, String> {
    let wif = Zeroizing::new(wif);
    let key = Zeroizing::new(wrapping_key);
    let (account, encrypted_vault) = core_seal_wif(
        wif.trim(),
        network.core(),
        key_bytes(&key)?,
        &rand::random(),
    )?;
    Ok(SealedBitcoinSingleKeyDto {
        account: BitcoinSingleKeyAccountDto::from_core(account)?,
        encrypted_vault,
    })
}

pub fn open_bitcoin_single_key_vault(
    account: BitcoinSingleKeyAccountDto,
    encrypted_vault: String,
    wrapping_key: Vec<u8>,
) -> Result<RustBitcoinSingleKeySigner, String> {
    let key = Zeroizing::new(wrapping_key);
    let (session, handle) = core_open_vault(&account.core(), &encrypted_vault, key_bytes(&key)?)?;
    Ok(RustBitcoinSingleKeySigner { session, handle })
}

pub fn export_bitcoin_single_key_wif(
    account: BitcoinSingleKeyAccountDto,
    encrypted_vault: String,
    wrapping_key: Vec<u8>,
) -> Result<String, String> {
    let key = Zeroizing::new(wrapping_key);
    Ok(core_export_wif(&account.core(), &encrypted_vault, key_bytes(&key)?)?.to_string())
}

pub fn bitcoin_single_key_script_pubkey(
    account: BitcoinSingleKeyAccountDto,
) -> Result<String, String> {
    bitcoin_single_key_script_pubkey_hex(&account.core())
}

pub fn plan_bitcoin_single_key_transfer(
    account: BitcoinSingleKeyAccountDto,
    utxos: Vec<BitcoinSingleKeyUtxoDto>,
    recipients: Vec<BitcoinRecipientDto>,
    fee_rate_sat_vb: u64,
    rbf: bool,
) -> Result<BitcoinSingleKeyPlanDto, String> {
    let core_utxos: Vec<BitcoinSingleKeyUtxo> = utxos
        .into_iter()
        .map(|u| BitcoinSingleKeyUtxo {
            txid: u.txid,
            vout: u.vout,
            value_sat: u.value_sat,
            script_pubkey_hex: u.script_pubkey_hex,
        })
        .collect();
    let core_recipients: Vec<BitcoinRecipient> = recipients
        .into_iter()
        .map(|r| BitcoinRecipient {
            address: r.address,
            amount_sat: r.amount_sat,
        })
        .collect();
    let plan = plan_bitcoin_single_key_transaction(
        account.network.core(),
        &account.core(),
        &core_utxos,
        &core_recipients,
        fee_rate_sat_vb,
        rbf,
    )?;
    BitcoinSingleKeyPlanDto::from_core(plan)
}

pub fn verify_bitcoin_single_key_transfer(
    plan: BitcoinSingleKeyPlanDto,
    raw_transaction_hex: String,
) -> Result<SignedBitcoinTransactionDto, String> {
    verify_signed_bitcoin_single_key_transaction(&plan.core(), &raw_transaction_hex)
        .map(SignedBitcoinTransactionDto::from_core)
}
