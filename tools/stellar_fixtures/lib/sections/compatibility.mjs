// R26.12, R1.6-1.7, R1.11, R4, R22: storage compatibility, admission and policy freshness cases.
import { ROLES } from '../keys.mjs';
import { WALLET_IDENTITY } from '../constants.mjs';
import { mobile } from '../targets.mjs';

function familyDecoding() {
  return [
    { id: 'legacy_null_network_key', input: { networkKey: null }, expected: { family: 'evm' } },
    { id: 'legacy_empty_network_key', input: { networkKey: '' }, expected: { family: 'evm' } },
    { id: 'legacy_missing_family_field', input: { storedNetwork: { chainId: 56, name: 'BNB Smart Chain' } }, expected: { family: 'evm' } },
    { id: 'legacy_bare_numeric_chain_id', input: { networkKey: '137' }, expected: { family: 'evm' } },
    { id: 'explicit_stellar_family', input: { family: 'stellar', networkKey: 'stellar:testnet' }, expected: { family: 'stellar' } },
    { id: 'unknown_explicit_family', input: { family: 'cosmos', networkKey: 'cosmos:hub' }, expected: { decision: 'reject', family: null, neverDefaultsToEvm: true } },
    { id: 'merchant_key_not_wallet_key', input: { networkKey: 'stellar:mainnet', context: 'wallet_route' }, expected: { decision: 'reject', httpStatus: 404, code: 'STELLAR_NETWORK_UNSUPPORTED' } },
  ];
}

function lifecycle() {
  const address = ROLES.source().publicKey();
  const record = { walletIdentity: WALLET_IDENTITY, networkKey: 'stellar:testnet', gAddress: address, admittedAt: '2026-12-20T08:00:00.000Z' };
  return [
    {
      id: 'downgrade_then_reupgrade',
      steps: ['provision_stellar', 'install_build_without_stellar', 'use_evm_wallet', 'install_build_with_stellar'],
      expected: {
        olderBuildSees: { addressesByFamily: 'unchanged', enabledFamilies: 'unchanged', activeNetworkKey: 'unchanged' },
        afterReupgrade: { stellarRecords: 'reused_and_verified', resealed: false, gAddress: address },
      },
    },
    {
      id: 'lock_during_provisioning',
      steps: ['start_provisioning', 'vault_locks_before_seal_commit'],
      expected: { partialRecord: false, retryAfterNextUnlock: true },
    },
    {
      id: 'offline_launch_with_admission_record',
      state: { network: 'offline', policyAdmissionRecord: record },
      expected: { showAddress: address, showQr: address, balanceDisplay: '0', networkRequests: 0, sends: 'blocked_until_online' },
    },
    {
      id: 'offline_launch_without_admission_record',
      state: { network: 'offline', policyAdmissionRecord: null },
      expected: { showStellar: false, provision: false },
    },
    {
      id: 'stale_policy_with_admission_record',
      state: { policyAgeSeconds: 86401, freshnessLimitSeconds: 86400, policyAdmissionRecord: record },
      expected: { sendsAndTrustlineChanges: 'blocked', addressDisplay: 'available' },
    },
    {
      id: 'balances_independent_of_history',
      steps: ['account_state_loaded', 'history_request_fails', 'older_history_page_requested', 'history_truncated'],
      expected: {
        balances: 'shown_from_account_state_without_waiting_for_history',
        balanceValuesChangedByHistory: false,
        historyMessage: 'older_history_may_be_missing',
        discoveryEvidenceFromHistory: 'never_used_for_balances',
      },
    },
    {
      id: 'imported_wallet',
      state: { walletOrigin: 'imported' },
      expected: { offerStellar: false },
    },
    {
      id: 'disabled_after_use',
      state: { stellarEnabled: false, policyAdmissionRecord: record, journalEntries: 1 },
      expected: { custody: 'preserved', admissionRecord: 'preserved', journal: 'preserved', actions: 'hidden', reconciliation: 'read_only_continues' },
    },
    {
      id: 'emergency_shutdown_then_resume',
      steps: ['shutdown_on', 'shutdown_off'],
      expected: { duringShutdown: { actions: 'hidden', automaticRequests: 'stopped', records: 'unchanged' }, afterShutdown: 'reconcile_before_new_transactions' },
    },
    {
      id: 'remove_wallet_with_unresolved_entries',
      state: { journalStates: ['unknown_outcome', 'unresolved'] },
      expected: { warning: 'pending_stellar_transactions_may_complete', requiresExplicitConfirmation: true },
    },
  ];
}

export function generateCompatibility(writer) {
  writer.write(mobile('compatibility'), 'storage-and-policy.json', {
    fixtureSet: 'compatibility',
    requirements: ['1.6', '1.7', '1.8', '1.11', '2.7', '17.12', '4.6', '4.7', '4.8', '4.11', '4.12', '4.13', '22.2', '22.3', '22.4', '22.5', '22.6', '22.11', '22.12', '26.12'],
    description: 'Family decoding for legacy and explicit keys, downgrade safety, provisioning under lock, offline display and policy freshness.',
    familyDecoding: familyDecoding(),
    lifecycle: lifecycle(),
  });
}
