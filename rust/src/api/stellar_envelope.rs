use super::stellar_transaction::{StellarMemoKindDto, StellarNetworkDto};
use owllet_core::{
    decode_stellar_account_id as account,
    stellar_session::{
        inspect_envelope_xdr, StellarAllowedOperation, StellarEnvelopeSigningPolicy,
        StellarSorobanArgSummary, StellarValidityWindow,
    },
    transactions::stellar_memo::StellarMemoType,
    StellarNetwork,
};

pub enum StellarAllowedOpDto {
    CreateAccount,
    Payment,
    PathPaymentStrictSend,
    PathPaymentStrictReceive,
    ChangeTrust,
    InvokeHostFunction,
    ExtendFootprintTtl,
    RestoreFootprint,
    AccountMerge,
}

pub struct StellarEnvelopePolicyDto {
    pub network: StellarNetworkDto,
    pub expected_source: String,
    pub max_fee: u32,
    pub max_operations: u8,
    pub allowed_ops: Vec<StellarAllowedOpDto>,
    pub require_tx_source: bool,
    pub require_time_bounds: bool,
    pub now_unix: Option<u64>,
    pub max_validity_secs: Option<u64>,
    pub allow_v2_preconditions: bool,
}

pub struct StellarSorobanInvocationDto {
    pub kind: String,
    pub depth: u8,
    pub contract_address: Option<String>,
    pub function_name: Option<String>,
    pub args_display: Vec<String>,
}

pub struct StellarSorobanAuthDto {
    pub uses_source_account: bool,
    pub signer_address: Option<String>,
    pub invocations: Vec<StellarSorobanInvocationDto>,
}

pub struct StellarEnvelopeOpSummaryDto {
    pub kind: String,
    pub source_override: Option<String>,
    pub authorized_by_expected_source: bool,
    pub destination: Option<String>,
    pub asset: Option<String>,
    pub amount: Option<String>,
    pub dest_asset: Option<String>,
    pub dest_min: Option<String>,
    pub send_max: Option<String>,
    pub dest_amount: Option<String>,
    pub host_function_kind: Option<String>,
    pub contract_address: Option<String>,
    pub contract_function: Option<String>,
    pub contract_args_display: Vec<String>,
    pub soroban_auth: Vec<StellarSorobanAuthDto>,
    pub extend_to: Option<u32>,
}

pub struct StellarEnvelopeSummaryDto {
    pub network: StellarNetworkDto,
    pub hash_hex: String,
    pub tx_source: String,
    pub is_tx_source: bool,
    pub fee: u32,
    pub sequence: String,
    pub memo_kind: StellarMemoKindDto,
    pub memo_value: Option<String>,
    pub min_time: Option<u64>,
    pub max_time: Option<u64>,
    pub has_v2_preconditions: bool,
    pub extra_signers_count: u32,
    pub operations: Vec<StellarEnvelopeOpSummaryDto>,
    pub existing_signatures: u32,
    pub already_signed_by_expected_source: bool,
    pub has_unrecognized_args: bool,
}

pub(crate) fn policy_into_core(
    policy: StellarEnvelopePolicyDto,
) -> Result<StellarEnvelopeSigningPolicy, String> {
    let network = match policy.network {
        StellarNetworkDto::Pubnet => StellarNetwork::Pubnet,
        StellarNetworkDto::Testnet => StellarNetwork::Testnet,
    };
    let expected_source = account(&policy.expected_source)?;
    let allowed_ops = policy
        .allowed_ops
        .into_iter()
        .map(|op| match op {
            StellarAllowedOpDto::CreateAccount => StellarAllowedOperation::CreateAccount,
            StellarAllowedOpDto::Payment => StellarAllowedOperation::Payment,
            StellarAllowedOpDto::PathPaymentStrictSend => {
                StellarAllowedOperation::PathPaymentStrictSend
            }
            StellarAllowedOpDto::PathPaymentStrictReceive => {
                StellarAllowedOperation::PathPaymentStrictReceive
            }
            StellarAllowedOpDto::ChangeTrust => StellarAllowedOperation::ChangeTrust,
            StellarAllowedOpDto::InvokeHostFunction => StellarAllowedOperation::InvokeHostFunction,
            StellarAllowedOpDto::ExtendFootprintTtl => StellarAllowedOperation::ExtendFootprintTtl,
            StellarAllowedOpDto::RestoreFootprint => StellarAllowedOperation::RestoreFootprint,
            StellarAllowedOpDto::AccountMerge => StellarAllowedOperation::AccountMerge,
        })
        .collect();
    let max_validity = match (policy.now_unix, policy.max_validity_secs) {
        (Some(now_unix), Some(max_validity_secs)) => Some(StellarValidityWindow {
            now_unix,
            max_validity_secs,
        }),
        (None, None) => None,
        _ => return Err("Both now_unix and max_validity_secs are required together".into()),
    };
    Ok(StellarEnvelopeSigningPolicy {
        network,
        expected_source,
        max_fee: policy.max_fee,
        max_operations: policy.max_operations,
        allowed_ops,
        require_tx_source: policy.require_tx_source,
        require_time_bounds: policy.require_time_bounds,
        max_validity,
        allow_v2_preconditions: policy.allow_v2_preconditions,
    })
}

fn format_soroban_arg(arg: &StellarSorobanArgSummary) -> String {
    match arg {
        StellarSorobanArgSummary::Bool(b) => b.to_string(),
        StellarSorobanArgSummary::Void => "void".into(),
        StellarSorobanArgSummary::U32(v) => v.to_string(),
        StellarSorobanArgSummary::I32(v) => v.to_string(),
        StellarSorobanArgSummary::U64(v) => v.to_string(),
        StellarSorobanArgSummary::I64(v) => v.to_string(),
        StellarSorobanArgSummary::U128(s) => format!("u128:{s}"),
        StellarSorobanArgSummary::I128(s) => format!("i128:{s}"),
        StellarSorobanArgSummary::Address(a) => a.clone(),
        StellarSorobanArgSummary::Symbol(s) => format!("\"{}\"", escape_display_str(s)),
        StellarSorobanArgSummary::String(s) => format!("\"{}\"", escape_display_str(s)),
        StellarSorobanArgSummary::BytesHex(h) => format!("0x{h}"),
        StellarSorobanArgSummary::Vec(items) => {
            let joined = items
                .iter()
                .map(format_soroban_arg)
                .collect::<Vec<_>>()
                .join(", ");
            format!("[{joined}]")
        }
        StellarSorobanArgSummary::Map(entries) => {
            let joined = entries
                .iter()
                .map(|(k, v)| format!("{}: {}", format_soroban_arg(k), format_soroban_arg(v)))
                .collect::<Vec<_>>()
                .join(", ");
            format!("{{{joined}}}")
        }
        other => format!("unrecognized({other:?})"),
    }
}

fn escape_display_str(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    for ch in raw.chars() {
        match ch {
            '\\' => out.push_str("\\\\"),
            '"' => out.push_str("\\\""),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            _ => out.push(ch),
        }
    }
    out
}

pub fn inspect_stellar_envelope_xdr(
    envelope_xdr: Vec<u8>,
    policy: StellarEnvelopePolicyDto,
) -> Result<StellarEnvelopeSummaryDto, String> {
    let core_policy = policy_into_core(policy)?;
    let summary = inspect_envelope_xdr(&envelope_xdr, &core_policy)
        .map_err(|m| format!("Stellar mismatch: {m:?}"))?;
    let network = match summary.network {
        StellarNetwork::Pubnet => StellarNetworkDto::Pubnet,
        StellarNetwork::Testnet => StellarNetworkDto::Testnet,
    };
    let memo_kind = match summary.memo_kind {
        StellarMemoType::None => StellarMemoKindDto::None,
        StellarMemoType::Text => StellarMemoKindDto::Text,
        StellarMemoType::Id => StellarMemoKindDto::Id,
        StellarMemoType::Hash => StellarMemoKindDto::Hash,
        StellarMemoType::Return => StellarMemoKindDto::ReturnHash,
    };
    let operations = summary
        .operations
        .into_iter()
        .map(|op| StellarEnvelopeOpSummaryDto {
            kind: format!("{:?}", op.kind),
            source_override: op.source_override,
            authorized_by_expected_source: op.authorized_by_expected_source,
            destination: op.destination,
            asset: op.asset,
            amount: op.amount.map(|v| v.to_string()),
            dest_asset: op.dest_asset,
            dest_min: op.dest_min.map(|v| v.to_string()),
            send_max: op.send_max.map(|v| v.to_string()),
            dest_amount: op.dest_amount.map(|v| v.to_string()),
            host_function_kind: op.host_function_kind.map(|k| format!("{k:?}")),
            contract_address: op.contract_address,
            contract_function: op.contract_function,
            contract_args_display: op.contract_args.iter().map(format_soroban_arg).collect(),
            soroban_auth: op
                .soroban_auth
                .into_iter()
                .map(|a| StellarSorobanAuthDto {
                    uses_source_account: a.uses_source_account,
                    signer_address: a.signer_address,
                    invocations: a
                        .invocations
                        .into_iter()
                        .map(|inv| StellarSorobanInvocationDto {
                            kind: format!("{:?}", inv.kind),
                            depth: inv.depth,
                            contract_address: inv.contract_address,
                            function_name: inv.function_name,
                            args_display: inv.args.iter().map(format_soroban_arg).collect(),
                        })
                        .collect(),
                })
                .collect(),
            extend_to: op.extend_to,
        })
        .collect();
    Ok(StellarEnvelopeSummaryDto {
        network,
        hash_hex: hex::encode(summary.hash),
        tx_source: summary.tx_source,
        is_tx_source: summary.is_tx_source,
        fee: summary.fee,
        sequence: summary.sequence.to_string(),
        memo_kind,
        memo_value: summary.memo_value,
        min_time: summary.preconditions.min_time,
        max_time: summary.preconditions.max_time,
        has_v2_preconditions: summary.preconditions.has_v2_fields,
        extra_signers_count: summary.preconditions.extra_signers_count as u32,
        operations,
        existing_signatures: summary.existing_signatures as u32,
        already_signed_by_expected_source: summary.already_signed_by_expected_source,
        has_unrecognized_args: summary.has_unrecognized_args,
    })
}
