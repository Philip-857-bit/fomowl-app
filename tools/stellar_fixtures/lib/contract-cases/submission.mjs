// Conformance cases for submit, transaction status and sequence lookup, bound to a real signed envelope.
import { describeTransaction } from '../envelope.mjs';
import { signedCanonical } from '../intents.mjs';
import { sequenceLookupCases } from './sequence-lookup.mjs';
import { conforms, gatewayError, mutate, violates, COVERAGE, INTENT_ID, LATER, OBSERVED, SCHEMA_VERSION, WALLET } from './common.mjs';


function submit() {
  const { transactionHash, envelopeXdr } = describeTransaction(signedCanonical('payment_xlm'));
  const request = { walletAddress: WALLET, intentId: INTENT_ID, expectedTransactionHash: transactionHash, envelopeXdr };
  const accepted = { schemaVersion: SCHEMA_VERSION, status: 'accepted', transactionHash, observedLedger: OBSERVED };
  const rejected = (resultCode, cls) => ({ schemaVersion: SCHEMA_VERSION, status: 'rejected', transactionHash, resultCode, class: cls });
  const unknown = { schemaVersion: SCHEMA_VERSION, status: 'unknown', transactionHash, relayAttempted: true, retryAfterSeconds: 2 };
  const inFlight = { schemaVersion: SCHEMA_VERSION, status: 'in_flight', transactionHash, retryAfterSeconds: 2 };
  const op = 'postSubmit';
  return [
    conforms('submit_accepted', op, 200, { request, body: accepted, clientInterpretation: 'submitted_poll_status' }),
    conforms('submit_duplicate', op, 200, { request, body: { ...accepted, status: 'duplicate' }, clientInterpretation: 'submitted_poll_status' }),
    conforms('submit_rejected_malformed', op, 200, { request, body: rejected('txMALFORMED', 'malformed'), clientInterpretation: 'definitive_rejection' }),
    conforms('submit_rejected_bad_seq', op, 200, { request, body: rejected('txBAD_SEQ', 'sequence'), clientInterpretation: 'non_definitive_reconcile' }),
    conforms('submit_rejected_bad_auth', op, 200, { request, body: rejected('txBAD_AUTH', 'auth'), clientInterpretation: 'definitive_only_without_prior_uncertain_relay' }),
    conforms('submit_unknown_after_relay', op, 200, { request, body: unknown, clientInterpretation: 'unknown_outcome_count_relay_attempt' }),
    conforms('submit_accepted_without_ledger_metadata', op, 200, {
      request, body: unknown,
      description: 'The provider accepted the bytes but no ledger header could be observed. The gateway reports unknown with relayAttempted true; it never invents a ledger or reports rejection.',
      clientInterpretation: 'unknown_outcome_count_relay_attempt',
    }),
    conforms('submit_unknown_not_relayed', op, 200, {
      request, body: { ...unknown, relayAttempted: false }, clientInterpretation: 'unknown_outcome_no_relay_attempt_counted',
    }),
    conforms('submit_in_flight', op, 202, { request, body: inFlight, clientInterpretation: 'wait_retry_after_then_query_status_not_a_relay_attempt' }),
    conforms('submit_coordination_unavailable', op, 503, {
      request, headers: { 'Retry-After': '5' },
      body: gatewayError('STELLAR_COORDINATION_UNAVAILABLE', 'Submission coordination temporarily unavailable.', 5),
      clientInterpretation: 'pre_relay_retryable_no_relay_attempt',
    }),
    conforms('submit_provider_hash_mismatch', op, 502, {
      request, body: gatewayError('STELLAR_PROVIDER_HASH_MISMATCH', 'Provider returned a different hash.'),
      clientInterpretation: 'unknown_outcome_reconcile',
    }),
    violates('submit_accepted_missing_observed_ledger', op, 200, 'schema', { request, body: mutate(accepted, 'observedLedger') }),
    violates('submit_accepted_missing_hash', op, 200, 'schema', { request, body: mutate(accepted, 'transactionHash') }),
    violates('submit_accepted_other_hash', op, 200, 'semantic', { request, body: { ...accepted, transactionHash: 'ab'.repeat(32) } }),
    violates('submit_accepted_on_wrong_network_route', op, 200, 'semantic', { networkKey: 'stellar:pubnet', request, body: accepted }),
    violates('submit_rejected_missing_class', op, 200, 'schema', { request, body: mutate(rejected('txBAD_SEQ', 'sequence'), 'class') }),
    violates('submit_rejected_missing_result_code', op, 200, 'schema', { request, body: mutate(rejected('txBAD_SEQ', 'sequence'), 'resultCode') }),
    violates('submit_unknown_missing_relay_flag', op, 200, 'schema', { request, body: mutate(unknown, 'relayAttempted') }),
    violates('submit_in_flight_zero_retry', op, 202, 'schema', { request, body: { ...inFlight, retryAfterSeconds: 0 } }),
    violates('submit_in_flight_missing_retry', op, 202, 'schema', { request, body: mutate(inFlight, 'retryAfterSeconds') }),
    violates('submit_coordination_unavailable_missing_retry', op, 503, 'schema', {
      request, body: gatewayError('STELLAR_COORDINATION_UNAVAILABLE', 'Submission coordination temporarily unavailable.'),
    }),
    violates('submit_request_with_secret_field', op, 200, 'request', { target: 'request', request: { ...request, secretKey: 'redacted' } }),
    violates('submit_request_uppercase_hash', op, 200, 'request', { target: 'request', request: { ...request, expectedTransactionHash: transactionHash.toUpperCase() } }),
  ];
}

function transaction() {
  const { transactionHash } = describeTransaction(signedCanonical('payment_xlm'));
  const request = { walletAddress: WALLET, transactionHash };
  const base = { schemaVersion: SCHEMA_VERSION, transactionHash, observedLedger: LATER, coverage: { ...COVERAGE, toLedger: LATER.sequence } };
  const success = { ...base, status: 'success', ledger: 1000125, closeTime: new Date(Date.parse(OBSERVED.closeTime) + 10000).toISOString(), feeChargedStroops: '100' };
  const op = 'postTransaction';
  return [
    conforms('transaction_success', op, 200, { request, body: success }),
    conforms('transaction_failed', op, 200, { request, body: { ...success, status: 'failed', resultCode: 'op_underfunded' }, clientInterpretation: 'failed_sequence_consumed_fee_charged' }),
    conforms('transaction_pending', op, 200, { request, body: { ...base, status: 'pending' } }),
    conforms('transaction_not_found', op, 200, { request, body: { ...base, status: 'not_found' }, clientInterpretation: 'not_found_in_coverage_never_failed_or_rejected' }),
    conforms('transaction_rejected_cached_malformed', op, 200, {
      request, body: { ...base, status: 'rejected', resultCode: 'txMALFORMED', class: 'malformed', evidence: 'cached_submit_rejection' },
    }),
    conforms('transaction_during_full_maintenance', op, 200, { request, body: { ...base, status: 'pending' }, policy: { maintenance: 'full' } }),
    violates('transaction_success_missing_ledger', op, 200, 'schema', { request, body: mutate(success, 'ledger') }),
    violates('transaction_failed_missing_fee', op, 200, 'schema', { request, body: mutate({ ...success, status: 'failed' }, 'feeChargedStroops') }),
    violates('transaction_pending_with_ledger', op, 200, 'schema', { request, body: { ...base, status: 'pending', ledger: 1000125 } }),
    violates('transaction_rejected_from_ambiguous_class', op, 200, 'schema', {
      request, body: { ...base, status: 'rejected', resultCode: 'txBAD_SEQ', class: 'sequence', evidence: 'cached_submit_rejection' },
    }),
    violates('transaction_rejected_without_evidence', op, 200, 'schema', { request, body: { ...base, status: 'rejected', resultCode: 'txMALFORMED', class: 'malformed' } }),
    violates('transaction_success_after_observed_ledger', op, 200, 'semantic', { request, body: { ...success, ledger: LATER.sequence + 1 } }),
    violates('transaction_hash_differs', op, 200, 'semantic', { request, body: { ...success, transactionHash: 'cd'.repeat(32) } }),
  ];
}

export function submissionCases() {
  return [...submit(), ...transaction(), ...sequenceLookupCases()];
}
