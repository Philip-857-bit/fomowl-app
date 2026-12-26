// Conformance cases for POST /sequence-lookup (revision 1.0.0-draft.3): a definitive result, scan exhaustion
// and no match within coverage stay distinct; scannedMinSequence is null when no source-account
// transaction was observed, including at the page limit.
import { ROLES } from '../keys.mjs';
import { conforms, mutate, violates, COVERAGE, SCHEMA_VERSION, TX_SEQUENCE, WALLET } from './common.mjs';

const NEXT_SEQUENCE = (BigInt(TX_SEQUENCE) + 1n).toString();
const ABOVE_TARGET = (BigInt(NEXT_SEQUENCE) + 1000n).toString();
const op = 'postSequenceLookup';

function bodies(accountId) {
  const found = {
    schemaVersion: SCHEMA_VERSION, result: 'found', coverage: COVERAGE,
    transaction: {
      transactionHash: 'ef'.repeat(32), sourceAccount: accountId, sourceAccountSequence: NEXT_SEQUENCE,
      successful: true, ledger: 1000120, closeTime: '2026-12-26T11:19:45.000Z', feeChargedStroops: '100',
    },
  };
  const notFound = (scanStop, scannedMinSequence) => ({
    schemaVersion: SCHEMA_VERSION, result: 'not_found_in_coverage', scanStop,
    scanExhausted: scanStop === 'page_limit', scannedMinSequence, coverage: COVERAGE,
  });
  return { found, notFound };
}

function positiveCases(request, { found, notFound }) {
  return [
    conforms('sequence_lookup_found_other_transaction', op, 200, { request, body: found, clientInterpretation: 'superseded_sequence_consumed_by_other_transaction' }),
    conforms('sequence_lookup_found_failed_transaction', op, 200, {
      request, body: mutate(found, 'transaction.successful', false),
      clientInterpretation: 'definitive_failed_transaction_at_sequence_fee_charged',
    }),
    conforms('sequence_lookup_passed_target', op, 200, {
      request, body: notFound('passed_target', TX_SEQUENCE), clientInterpretation: 'no_match_in_coverage_unresolved',
    }),
    conforms('sequence_lookup_page_limit_own_transactions_above_target', op, 200, {
      request, body: notFound('page_limit', ABOVE_TARGET), clientInterpretation: 'scan_exhausted_unresolved_keep_reconciling',
    }),
    conforms('sequence_lookup_page_limit_incoming_only', op, 200, {
      request, body: notFound('page_limit', null),
      description: 'Five full pages held only incoming or other-source transactions, so no requested-source sequence was observed.',
      clientInterpretation: 'scan_exhausted_unresolved_keep_reconciling',
    }),
    conforms('sequence_lookup_empty_history', op, 200, {
      request, body: notFound('oldest_record_reached', null), clientInterpretation: 'coverage_incomplete_unresolved',
    }),
    conforms('sequence_lookup_history_ended_above_target', op, 200, {
      request, body: notFound('oldest_record_reached', ABOVE_TARGET), clientInterpretation: 'coverage_incomplete_unresolved',
    }),
  ];
}

function negativeCases(request, { found, notFound }, otherAccount) {
  return [
    violates('sequence_lookup_found_other_sequence', op, 200, 'semantic', { request, body: mutate(found, 'transaction.sourceAccountSequence', TX_SEQUENCE) }),
    violates('sequence_lookup_found_other_source', op, 200, 'semantic', { request, body: mutate(found, 'transaction.sourceAccount', otherAccount) }),
    violates('sequence_lookup_found_missing_source', op, 200, 'schema', { request, body: mutate(found, 'transaction.sourceAccount') }),
    violates('sequence_lookup_found_with_scan_stop', op, 200, 'schema', { request, body: { ...found, scanStop: 'passed_target' } }),
    violates('sequence_lookup_not_found_missing_scan_stop', op, 200, 'schema', { request, body: mutate(notFound('page_limit', null), 'scanStop') }),
    violates('sequence_lookup_not_found_missing_min_sequence_key', op, 200, 'schema', { request, body: mutate(notFound('oldest_record_reached', null), 'scannedMinSequence') }),
    violates('sequence_lookup_min_sequence_zero', op, 200, 'schema', { request, body: notFound('oldest_record_reached', '0') }),
    violates('sequence_lookup_passed_target_with_null_min', op, 200, 'schema', { request, body: notFound('passed_target', null) }),
    violates('sequence_lookup_passed_target_not_below_target', op, 200, 'semantic', { request, body: notFound('passed_target', NEXT_SEQUENCE) }),
    violates('sequence_lookup_page_limit_not_exhausted', op, 200, 'schema', { request, body: { ...notFound('page_limit', null), scanExhausted: false } }),
    violates('sequence_lookup_oldest_record_marked_exhausted', op, 200, 'schema', { request, body: { ...notFound('oldest_record_reached', null), scanExhausted: true } }),
    violates('sequence_lookup_page_limit_after_passing_target', op, 200, 'semantic', {
      request, body: notFound('page_limit', TX_SEQUENCE),
      description: 'A requested-source sequence below the target was observed, so the scan must report passed_target.',
    }),
    violates('sequence_lookup_history_ended_at_target', op, 200, 'semantic', {
      request, body: notFound('oldest_record_reached', NEXT_SEQUENCE),
      description: 'A requested-source transaction at the target sequence must be reported as found.',
    }),
    violates('sequence_lookup_request_sequence_zero', op, 200, 'request', { target: 'request', request: { ...request, sequence: '0' } }),
  ];
}

export function sequenceLookupCases() {
  const accountId = ROLES.source().publicKey();
  const request = { walletAddress: WALLET, accountId, sequence: NEXT_SEQUENCE };
  const built = bodies(accountId);
  return [...positiveCases(request, built), ...negativeCases(request, built, ROLES.destination().publicKey())];
}
