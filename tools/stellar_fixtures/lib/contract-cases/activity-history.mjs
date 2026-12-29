// Conformance cases for discovery activity and operation history.
import { sep5Keypair } from '../keys.mjs';
import { USDC_ISSUERS } from '../constants.mjs';
import { conforms, mutate, violates, COVERAGE, OBSERVED, SCHEMA_VERSION, WALLET } from './common.mjs';

const account = (index) => sep5Keypair('test1', index).publicKey();
const FULL = { fromLedger: 2, toLedger: OBSERVED.sequence, coverageLimited: false };

function activity() {
  const ids = [account(0), account(4), account(5), account(6)];
  const request = { walletAddress: WALLET, accountIds: ids };
  const body = {
    schemaVersion: SCHEMA_VERSION,
    observedLedger: OBSERVED,
    results: [
      { accountId: ids[0], existence: 'found', history: 'activity_found', coverage: COVERAGE },
      { accountId: ids[1], existence: 'not_found', history: 'no_activity_proven', coverage: FULL },
      { accountId: ids[2], existence: 'not_found', history: 'no_activity_in_coverage', coverage: COVERAGE },
      { accountId: ids[3], existence: 'unavailable', history: 'unavailable', coverage: COVERAGE },
    ],
  };
  const op = 'postActivity';
  return [
    conforms('activity_mixed_evidence', op, 200, {
      request,
      body,
      clientInterpretation: {
        [ids[0]]: 'used',
        [ids[1]]: 'unused_proven',
        [ids[2]]: 'not_proven_unused_keep_scanning',
        [ids[3]]: 'unavailable_retry_never_unused',
      },
    }),
    violates('activity_proven_with_limited_coverage', op, 200, 'schema', { request, body: mutate(body, 'results.1.coverage', COVERAGE) }),
    violates('activity_found_account_without_activity', op, 200, 'schema', { request, body: mutate(body, 'results.0.history', 'no_activity_in_coverage') }),
    violates('activity_in_coverage_without_limit_flag', op, 200, 'schema', { request, body: mutate(body, 'results.2.coverage', FULL) }),
    violates('activity_missing_requested_account', op, 200, 'semantic', { request, body: mutate(body, 'results', body.results.slice(0, 3)) }),
    violates('activity_coverage_after_observed_ledger', op, 200, 'semantic', {
      request, body: mutate(body, 'results.0.coverage', { ...COVERAGE, toLedger: OBSERVED.sequence + 1 }),
    }),
    violates('activity_request_21_accounts', op, 200, 'request', {
      target: 'request', request: { walletAddress: WALLET, accountIds: Array.from({ length: 21 }, (_, i) => account(i)) },
    }),
    violates('activity_request_unknown_field', op, 200, 'request', { target: 'request', request: { ...request, includeBalances: true } }),
  ];
}

function history() {
  const source = account(0);
  const destination = account(1);
  const base = { ledger: 1000100, closeTime: '2026-12-26T09:00:00.000Z', successful: true, feeChargedStroops: '100', source, operationIndex: 0, type: 'payment' };
  const hash = (n) => n.toString(16).padStart(2, '0').repeat(32);
  const items = [
    { ...base, transactionHash: hash(1), destination, asset: 'native', amountStroops: '10000000', memoType: 'none' },
    { ...base, transactionHash: hash(2), destination, asset: 'native', amountStroops: '1', memoType: 'text', memoValue: '  deposit 7  ' },
    { ...base, transactionHash: hash(3), destination, asset: 'native', amountStroops: '1', memoType: 'text', memoValueBase64: '/w==' },
    { ...base, transactionHash: hash(4), destination, asset: 'native', amountStroops: '1', memoType: 'id', memoValue: '18446744073709551615' },
    { ...base, transactionHash: hash(5), destination, asset: 'native', amountStroops: '1', memoType: 'hash', memoValue: hash(171) },
    {
      ...base, transactionHash: hash(6), destination, destinationMuxedId: '420',
      asset: { code: 'USDC', issuer: USDC_ISSUERS['stellar:testnet'] }, amountStroops: '50000000', memoType: 'none',
    },
    { ...base, transactionHash: hash(7), successful: false, type: 'payment', destination, asset: 'native', amountStroops: '1', memoType: 'return', memoValue: hash(205) },
  ];
  const request = { walletAddress: WALLET, accountId: source, limit: 50, cursor: null };
  const body = { schemaVersion: SCHEMA_VERSION, items, nextCursor: '1000100-1', coverage: COVERAGE, truncated: false };
  const op = 'postHistory';
  return [
    conforms('history_page_every_memo_type', op, 200, { request, body }),
    violates('history_text_memo_without_value', op, 200, 'schema', { request, body: mutate(body, 'items.1.memoValue') }),
    violates('history_text_memo_both_encodings', op, 200, 'schema', { request, body: mutate(body, 'items.1.memoValueBase64', 'IA==') }),
    violates('history_id_memo_not_decimal', op, 200, 'schema', { request, body: mutate(body, 'items.3.memoValue', '42.0') }),
    violates('history_hash_memo_uppercase', op, 200, 'schema', { request, body: mutate(body, 'items.4.memoValue', hash(171).toUpperCase()) }),
    violates('history_none_memo_with_value', op, 200, 'schema', { request, body: mutate(body, 'items.0.memoValue', '') }),
    violates('history_amount_as_float', op, 200, 'schema', { request, body: mutate(body, 'items.0.amountStroops', '1.5') }),
    violates('history_coverage_inverted', op, 200, 'semantic', { request, body: mutate(body, 'coverage', { ...COVERAGE, fromLedger: COVERAGE.toLedger + 1 }) }),
    violates('history_request_limit_101', op, 200, 'request', { target: 'request', request: { ...request, limit: 101 } }),
  ];
}

export function activityHistoryCases() {
  return [...activity(), ...history()];
}
