// Conformance cases for capabilities, ledger, fees, assets, account, account-sequence and destination.
import { USDC_ISSUERS, MAX_INT64 } from '../constants.mjs';
import { ROLES } from '../keys.mjs';
import { muxedDestination } from '../intents.mjs';
import { conforms, gatewayError, mutate, violates, OBSERVED, SCHEMA_VERSION, WALLET, NETWORK, TX_SEQUENCE } from './common.mjs';

const USDC = { code: 'USDC', issuer: USDC_ISSUERS['stellar:testnet'] };
const ops = (status) => Object.fromEntries(
  ['account', 'accountSequence', 'destination', 'activity', 'history', 'submit', 'transaction', 'sequenceLookup'].map((name) => [name, status]),
);

function capabilities() {
  const healthy = {
    schemaVersion: SCHEMA_VERSION, networkKey: NETWORK, available: true, status: 'healthy', operations: ops('healthy'),
    coverage: { fullHistory: false, historyOldestLedger: 900000, statusOldestLedger: 900000 },
    limits: { maxActivityAddresses: 20, maxRequestBodyBytes: 16384, maxEnvelopeBase64Bytes: 8192, maxValiditySeconds: 300, historyPageMax: 100 },
  };
  const shutdown = { ...healthy, available: false, status: 'unavailable', operations: ops('unavailable') };
  return [
    conforms('capabilities_healthy', 'getCapabilities', 200, { body: healthy }),
    conforms('capabilities_emergency_shutdown', 'getCapabilities', 200, { body: shutdown, clientInterpretation: 'hide_stellar_actions_and_stop_automatic_requests' }),
    violates('capabilities_unavailable_reported_healthy', 'getCapabilities', 200, 'schema', { body: { ...healthy, available: false } }),
    violates('capabilities_503_not_declared', 'getCapabilities', 503, 'schema', { body: gatewayError('STELLAR_PROVIDER_UNAVAILABLE', 'Unavailable.') }),
  ];
}

function ledgerAndFees() {
  const ledger = { schemaVersion: SCHEMA_VERSION, networkKey: NETWORK, observedLedger: OBSERVED, baseReserveStroops: '5000000', baseFeeStroops: '100', protocolVersion: 23 };
  const fees = {
    schemaVersion: SCHEMA_VERSION, networkKey: NETWORK, observedLedger: OBSERVED, baseFeeStroops: '100',
    economyPerOpStroops: '100', normalPerOpStroops: '150', priorityPerOpStroops: '1000', stale: false,
  };
  return [
    conforms('ledger_fresh', 'getLedger', 200, { body: ledger }),
    violates('ledger_zero_base_fee', 'getLedger', 200, 'schema', { body: { ...ledger, baseFeeStroops: '0' } }),
    violates('ledger_missing_base_reserve', 'getLedger', 200, 'schema', { body: mutate(ledger, 'baseReserveStroops') }),
    violates('ledger_float_base_reserve', 'getLedger', 200, 'schema', { body: { ...ledger, baseReserveStroops: '0.5' } }),
    conforms('fees_fresh', 'getFees', 200, { body: fees }),
    conforms('fees_stale_percentiles', 'getFees', 200, {
      body: { ...fees, stale: true },
      clientInterpretation: 'percentiles_stale_minimum_fee_fresh_from_observed_ledger',
    }),
    violates('fees_below_network_minimum', 'getFees', 200, 'semantic', { body: { ...fees, baseFeeStroops: '200', economyPerOpStroops: '100' } }),
    violates('fees_unordered', 'getFees', 200, 'semantic', { body: { ...fees, normalPerOpStroops: '2000' } }),
    violates('fees_missing_minimum', 'getFees', 200, 'schema', { body: mutate(fees, 'baseFeeStroops') }),
  ];
}

function assets() {
  const list = {
    schemaVersion: SCHEMA_VERSION, networkKey: NETWORK,
    assets: [
      { kind: 'native', code: 'XLM', issuer: null, displayName: 'Stellar Lumens', decimals: 7, logoRef: 'xlm' },
      { kind: 'credit_alphanum4', code: 'USDC', issuer: USDC.issuer, displayName: 'USD Coin', decimals: 7, logoRef: 'usdc' },
    ],
  };
  return [
    conforms('assets_pinned', 'getAssets', 200, { body: list }),
    violates('assets_native_with_issuer', 'getAssets', 200, 'schema', { body: mutate(list, 'assets.0.issuer', USDC.issuer) }),
    violates('assets_issued_without_issuer', 'getAssets', 200, 'schema', { body: mutate(list, 'assets.1.issuer', null) }),
  ];
}

export function accountFoundBody(accountId) {
  return {
    schemaVersion: SCHEMA_VERSION, result: 'found', completeness: 'complete', observedLedger: OBSERVED,
    account: {
      accountId, sequence: TX_SEQUENCE, numSubentries: 1, numSponsoring: 0, numSponsored: 0,
      balances: [
        { asset: 'native', balanceStroops: '250000000', buyingLiabilitiesStroops: '0', sellingLiabilitiesStroops: '0' },
        {
          asset: USDC, balanceStroops: '50000000', limitStroops: MAX_INT64.toString(), buyingLiabilitiesStroops: '0', sellingLiabilitiesStroops: '0',
          authorization: 'authorized', issuerFlags: { authRequired: false, authRevocable: true, clawbackEnabled: false },
        },
      ],
      signers: [{ key: accountId, weight: 1 }],
      thresholds: { masterWeight: 1, low: 0, medium: 0, high: 0 },
    },
  };
}

function account() {
  const accountId = ROLES.source().publicKey();
  const request = { walletAddress: WALLET, accountId };
  const found = accountFoundBody(accountId);
  const notFound = { schemaVersion: SCHEMA_VERSION, result: 'not_found', observedLedger: OBSERVED };
  const op = 'postAccount';
  return [
    conforms('account_found_complete', op, 200, { request, body: found }),
    conforms('account_found_stale', op, 200, {
      request, body: found, receivedAt: new Date(Date.parse(OBSERVED.closeTime) + 45000).toISOString(),
      clientInterpretation: 'stale_refresh_before_review', freshness: { limitSeconds: 30, ageSeconds: 45 },
    }),
    conforms('account_not_found', op, 200, { request, body: notFound, clientInterpretation: 'definitive_absence_at_observed_ledger' }),
    conforms('account_incomplete_read', op, 503, {
      request, body: gatewayError('STELLAR_PROVIDER_UNAVAILABLE', 'Stellar provider temporarily unavailable.'),
      clientInterpretation: 'unavailable_never_empty_or_zero',
    }),
    violates('account_found_missing_completeness', op, 200, 'schema', { request, body: mutate(found, 'completeness') }),
    violates('account_found_without_account', op, 200, 'schema', { request, body: mutate(found, 'account') }),
    violates('account_found_sequence_zero', op, 200, 'schema', { request, body: mutate(found, 'account.sequence', '0') }),
    violates('account_issued_balance_missing_authorization', op, 200, 'schema', { request, body: mutate(found, 'account.balances.1.authorization') }),
    violates('account_issued_balance_missing_limit', op, 200, 'schema', { request, body: mutate(found, 'account.balances.1.limitStroops') }),
    violates('account_issued_balance_missing_issuer_flags', op, 200, 'schema', { request, body: mutate(found, 'account.balances.1.issuerFlags') }),
    violates('account_without_native_balance', op, 200, 'schema', { request, body: mutate(found, 'account.balances', [found.account.balances[1]]) }),
    violates('account_not_found_with_account', op, 200, 'schema', { request, body: { ...notFound, account: found.account } }),
    violates('account_found_for_other_account', op, 200, 'semantic', { request, body: mutate(found, 'account.accountId', ROLES.destination().publicKey()) }),
    violates('account_partial_variant', op, 200, 'schema', { request, body: { ...found, completeness: 'partial' } }),
  ];
}

function accountSequence() {
  const request = { walletAddress: WALLET, accountId: ROLES.source().publicKey() };
  const observation = { sequence: TX_SEQUENCE, ledger: OBSERVED.sequence, closeTime: OBSERVED.closeTime, coherent: true };
  const found = { schemaVersion: SCHEMA_VERSION, result: 'found', observation };
  const absent = { schemaVersion: SCHEMA_VERSION, result: 'not_found', observation: mutate(observation, 'sequence') };
  const op = 'postAccountSequence';
  return [
    conforms('sequence_found', op, 200, { request, body: found }),
    conforms('sequence_not_found', op, 200, { request, body: absent, clientInterpretation: 'definitive_absence_never_sequence_zero' }),
    conforms('sequence_incoherent', op, 503, {
      request, body: gatewayError('STELLAR_OBSERVATION_INCOHERENT', 'Account and ledger observations could not be bound.'),
      clientInterpretation: 'no_sequence_block_signing_and_expiry_proof',
    }),
    violates('sequence_found_missing_sequence', op, 200, 'schema', { request, body: mutate(found, 'observation.sequence') }),
    violates('sequence_found_zero', op, 200, 'schema', { request, body: mutate(found, 'observation.sequence', '0') }),
    violates('sequence_found_incoherent_flag', op, 200, 'schema', { request, body: mutate(found, 'observation.coherent', false) }),
    violates('sequence_found_missing_close_time', op, 200, 'schema', { request, body: mutate(found, 'observation.closeTime') }),
    violates('sequence_not_found_with_sequence', op, 200, 'schema', { request, body: { ...absent, observation } }),
  ];
}

function destination() {
  const g = ROLES.destination().publicKey();
  const m = muxedDestination();
  const op = 'postDestination';
  const gRequest = { walletAddress: WALLET, destination: g, asset: USDC };
  const gBody = {
    schemaVersion: SCHEMA_VERSION, observedLedger: OBSERVED, baseAccount: g, existence: 'found', memoRequired: 'not_set',
    trustline: { status: 'present', authorization: 'authorized', receiveCapacityStroops: '9223372036804775807' },
  };
  const mRequest = { walletAddress: WALLET, destination: m };
  const mBody = { schemaVersion: SCHEMA_VERSION, observedLedger: OBSERVED, baseAccount: g, muxedId: '420', existence: 'found', memoRequired: 'not_checked_muxed' };
  return [
    conforms('destination_g_with_trustline', op, 200, { request: gRequest, body: gBody }),
    conforms('destination_m_address', op, 200, { request: mRequest, body: mBody }),
    conforms('destination_memo_status_unavailable', op, 200, {
      request: gRequest, body: { ...gBody, memoRequired: 'unavailable' }, clientInterpretation: 'block_until_fresh_memo_status',
    }),
    conforms('destination_not_found', op, 200, {
      request: gRequest, body: { ...gBody, existence: 'not_found', trustline: { status: 'absent' } },
    }),
    violates('destination_m_missing_muxed_id', op, 200, 'schema', { request: mRequest, body: mutate(mBody, 'muxedId') }),
    violates('destination_m_wrong_muxed_id', op, 200, 'semantic', { request: mRequest, body: { ...mBody, muxedId: '421' } }),
    violates('destination_trustline_present_missing_capacity', op, 200, 'schema', { request: gRequest, body: mutate(gBody, 'trustline.receiveCapacityStroops') }),
    violates('destination_trustline_missing_for_asset_request', op, 200, 'semantic', { request: gRequest, body: mutate(gBody, 'trustline') }),
    violates('destination_not_found_with_trustline', op, 200, 'schema', { request: gRequest, body: { ...gBody, existence: 'not_found' } }),
  ];
}

export function readCases() {
  return [...capabilities(), ...ledgerAndFees(), ...assets(), ...account(), ...accountSequence(), ...destination()];
}
