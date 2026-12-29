// Horizon-only read exchanges: account state, coherent sequence observation (B22), destination and fees.
// Observation rule (stellar-providers.md section 5.2): the account read's `Latest-Ledger: L` header names the
// ledger; `last_modified_ledger <= L`; the close time comes from the exact lookup `GET /ledgers/{L}` and its
// sequence must equal L. `GET /ledgers?order=desc` is never used for an observation's close time.
import { ROLES } from '../keys.mjs';
import { TX, USDC_ISSUERS } from '../constants.mjs';
import { BASE_LEDGER, accountRead, closeTimeOf, ledgerLookup, observed } from '../horizon-records.mjs';

const incoherent = (reason) => ({ httpStatus: 503, code: 'STELLAR_OBSERVATION_INCOHERENT', reason, neverReports: 'sequence_0' });

function accountCases(id, absent) {
  const assetFlags = {
    request: `GET /assets?asset_code=USDC&asset_issuer=${USDC_ISSUERS['stellar:testnet']}`,
    response: { records: [{ flags: { auth_required: false, auth_revocable: true, auth_clawback_enabled: false } }] },
  };
  return [
    {
      id: 'account_state_complete', operation: 'postAccount', rule: 'verified_public_endpoints',
      exchanges: [accountRead(id), ledgerLookup(BASE_LEDGER), assetFlags],
      expected: {
        httpStatus: 200, result: 'found', observedLedger: observed(BASE_LEDGER), sequence: TX.sourceAccountSequence,
        nativeBalanceStroops: '250000000', usdcBalanceStroops: '50000000', issuerFlagsFrom: 'GET /assets',
      },
    },
    {
      id: 'account_issuer_flags_unavailable', operation: 'postAccount', rule: 'verified_public_endpoints',
      exchanges: [accountRead(id), ledgerLookup(BASE_LEDGER), { request: assetFlags.request, status: 503 }],
      expected: { httpStatus: 503, code: 'STELLAR_PROVIDER_UNAVAILABLE', reason: 'incomplete_read_never_partial' },
    },
    {
      id: 'account_state_independent_of_history', operation: 'postAccount', rule: 'verified_public_endpoints',
      exchanges: [accountRead(id), ledgerLookup(BASE_LEDGER), assetFlags],
      providerState: { historyEndpoints: 'unavailable_503', historyElderLedger: 'recent_90_days' },
      expected: {
        httpStatus: 200, result: 'found', observedLedger: observed(BASE_LEDGER), nativeBalanceStroops: '250000000',
        neverRequests: ['/operations', '/payments', '/transactions', '/effects'],
      },
      note: 'Current balances come from the account and asset reads only. History outages and short history coverage never delay or change them.',
    },
    {
      id: 'account_not_found', operation: 'postAccount', rule: 'verified_public_endpoints',
      exchanges: [accountRead(absent, { found: false }), ledgerLookup(BASE_LEDGER)],
      expected: { httpStatus: 200, result: 'not_found', observedLedger: observed(BASE_LEDGER) },
      note: 'Horizon returns Latest-Ledger on 404 as well. Live tests must use an address known to be unfunded; public SEP-0005 keys and the all-zero key can be funded on testnet by anyone.',
    },
  ];
}

function sequenceCases(id, absent) {
  const op = 'postAccountSequence';
  const racedLedger = 1000140;
  const latestLedger = 1000150;
  return [
    {
      id: 'sequence_exact_ledger_lookup', operation: op, rule: 'verified_public_endpoints',
      exchanges: [accountRead(id), ledgerLookup(BASE_LEDGER)],
      expected: { httpStatus: 200, result: 'found', observation: { sequence: TX.sourceAccountSequence, ledger: BASE_LEDGER, closeTime: closeTimeOf(BASE_LEDGER), coherent: true } },
    },
    {
      id: 'sequence_not_found_exact_ledger_lookup', operation: op, rule: 'verified_public_endpoints',
      exchanges: [accountRead(absent, { found: false }), ledgerLookup(BASE_LEDGER)],
      expected: { httpStatus: 200, result: 'not_found', observation: { ledger: BASE_LEDGER, closeTime: closeTimeOf(BASE_LEDGER), coherent: true } },
    },
    {
      id: 'sequence_ledger_lookup_mismatch', operation: op, rule: 'verified_public_endpoints',
      exchanges: [accountRead(id), ledgerLookup(BASE_LEDGER, { reportedSequence: BASE_LEDGER + 1 })],
      expected: incoherent('ledger_lookup_returned_other_sequence'),
    },
    {
      id: 'sequence_missing_latest_ledger_header', operation: op, rule: 'verified_public_endpoints',
      exchanges: [accountRead(id, { latestLedger: null })],
      expected: incoherent('latest_ledger_header_missing'),
    },
    {
      id: 'sequence_last_modified_after_latest_ledger', operation: op, rule: 'verified_public_endpoints',
      exchanges: [accountRead(id, { lastModified: BASE_LEDGER + 1 })],
      expected: incoherent('last_modified_ledger_after_latest_ledger'),
    },
    {
      id: 'sequence_ledger_lookup_unavailable', operation: op, rule: 'verified_public_endpoints',
      exchanges: [accountRead(id), ledgerLookup(BASE_LEDGER, { status: 503 })],
      expected: { httpStatus: 503, code: 'STELLAR_PROVIDER_UNAVAILABLE', neverReports: 'sequence_0' },
    },
    {
      id: 'stale_account_new_ledger_race', operation: op, rule: 'verified_public_endpoints',
      exchanges: [accountRead(id, { latestLedger: racedLedger }), ledgerLookup(racedLedger)],
      expected: {
        httpStatus: 200, result: 'found',
        observation: { sequence: TX.sourceAccountSequence, ledger: racedLedger, closeTime: closeTimeOf(racedLedger), coherent: true },
        neverRequests: ['GET /ledgers?order=desc&limit=1'],
        neverReports: { ledger: latestLedger, closeTime: closeTimeOf(latestLedger) },
        expiryProven: false,
      },
      note: `A lagging Horizon served the account at ledger ${racedLedger} (closes before maxTime) while ledger ${latestLedger} (closes after maxTime) already exists. Only the exact lookup of the account's own ledger may supply the close time, so this observation cannot prove expiry.`,
    },
  ];
}

function destinationAndFees(dest) {
  return [
    {
      id: 'destination_memo_required', operation: 'postDestination', rule: 'verified_public_endpoints',
      exchanges: [accountRead(dest, { memoRequired: true }), ledgerLookup(BASE_LEDGER)],
      expected: { httpStatus: 200, existence: 'found', memoRequired: 'required', trustline: { status: 'present', authorization: 'authorized' } },
    },
    {
      id: 'fees_minimum_from_exact_ledger', operation: 'getFees', rule: 'verified_public_endpoints',
      exchanges: [
        {
          request: 'GET /fee_stats',
          response: {
            last_ledger: String(BASE_LEDGER), last_ledger_base_fee: '100', ledger_capacity_usage: '0.50',
            fee_charged: { min: '100', mode: '100', p10: '100', p50: '100', p90: '150', p99: '1000', max: '5000' },
          },
        },
        ledgerLookup(BASE_LEDGER),
      ],
      expected: {
        httpStatus: 200, baseFeeStroops: '100', observedLedger: observed(BASE_LEDGER),
        invariant: 'every_percentile_at_least_baseFeeStroops',
        percentileMapping: 'unbound',
      },
      note: 'Only the minimum is normative: last_ledger_base_fee, confirmed by the exact ledger header. Which fee_stats percentiles map to economy, normal and priority stays unbound until they are compared with captured provider responses (Codex acceptance).',
    },
  ];
}

export function horizonReadCases() {
  const id = ROLES.source().publicKey();
  const absent = ROLES.newAccount().publicKey();
  return [...accountCases(id, absent), ...sequenceCases(id, absent), ...destinationAndFees(ROLES.destination().publicKey())];
}
