// R26.8, R16: event scripts for the Submission_Journal state machine (design "Submission journal").
// Times are seconds relative to signing. The entry's maxTime is 120 s after the signing-time ledger.
import { describeTransaction } from '../envelope.mjs';
import { signedCanonical } from '../intents.mjs';
import { ROLES } from '../keys.mjs';
import { TX } from '../constants.mjs';
import { mobile } from '../targets.mjs';

const MAX_RELAY_ATTEMPTS = 4;
const ENTRY_SEQUENCE = (BigInt(TX.sourceAccountSequence) + 1n).toString();
const OTHER_HASH = 'ef'.repeat(32);
const seqObs = (sequence, closeOffset, coherent = true) => ({ event: 'account_sequence', coherent, sequence, closeTimeOffsetFromMaxTime: closeOffset });

function entry() {
  const { transactionHash } = describeTransaction(signedCanonical('payment_xlm'));
  return {
    networkKey: TX.network,
    source: ROLES.source().publicKey(),
    sequence: ENTRY_SEQUENCE,
    maxTime: String(TX.maxTime),
    transactionHash,
    envelopeRef: 'envelopes/canonical-testnet.json#payment_xlm',
  };
}

const s = (id, requirements, events, expected, note) => ({ id, requirements, ...(note ? { note } : {}), events, expected });

function relayScripts() {
  return [
    s('double_tap', ['16.1', '16.2'], [
      { t: 0, event: 'confirm', intentId: 'A' }, { t: 0.2, event: 'confirm', intentId: 'A' },
    ], { journalEntries: 1, signings: 1, relayAttempts: 1, secondTap: 'ignored_same_intent' }),
    s('concurrent_sends_same_source', ['16.5', '16.32'], [
      { t: 0, event: 'confirm', intentId: 'A' }, { t: 1, event: 'confirm', intentId: 'B' },
    ], { intentB: 'blocked_source_locked', signings: 1, lockHeldBy: 'A' }),
    s('crash_before_attempt_record', ['16.3', '16.34'], [
      { t: 0, event: 'persist_entry' }, { t: 0.1, event: 'crash' }, { t: 5, event: 'restart' },
    ], { stateAfterRestart: 'pending', attemptsAfterRestart: 0, nextStep: 'relay_attempt_1', relayAttempts: 1 }),
    s('crash_after_relay_status_pending', ['16.16', '16.34'], [
      { t: 0, event: 'attempt_recorded', n: 1, outcome: null }, { t: 0.5, event: 'relay_sent' }, { t: 0.6, event: 'crash' },
      { t: 5, event: 'restart' }, { t: 5.1, event: 'transaction_status', status: 'pending' },
    ], { stateAfterRestart: 'unknown_outcome', finalState: 'submitted', relayAttempts: 1, resentBytes: false }),
    s('crash_after_relay_status_not_found', ['16.6', '16.34'], [
      { t: 0, event: 'attempt_recorded', n: 1, outcome: null }, { t: 0.6, event: 'crash' },
      { t: 5, event: 'restart' }, { t: 5.1, event: 'transaction_status', status: 'not_found' },
      { t: 5.2, event: 'attempt_recorded', n: 2, outcome: null }, { t: 5.5, event: 'submit_response', status: 'accepted' },
    ], { finalState: 'submitted', relayAttempts: 2, resentBytes: 'identical', reSigned: false }),
    s('lost_response_counts_across_restart', ['16.6', '16.34'], [
      { t: 0, event: 'attempt_recorded', n: 1, outcome: null }, { t: 0.5, event: 'response_lost' },
      { t: 2, event: 'attempt_recorded', n: 2, outcome: null }, { t: 2.5, event: 'response_lost' },
      { t: 3, event: 'crash' }, { t: 10, event: 'restart' }, { t: 10.1, event: 'transaction_status', status: 'not_found' },
      { t: 10.2, event: 'attempt_recorded', n: 3, outcome: null }, { t: 10.5, event: 'submit_response', status: 'unknown', relayAttempted: true },
      { t: 18.5, event: 'attempt_recorded', n: 4, outcome: null }, { t: 19, event: 'submit_response', status: 'unknown', relayAttempted: true },
      { t: 30, event: 'transaction_status', status: 'not_found' },
    ], { relayAttempts: MAX_RELAY_ATTEMPTS, furtherRelays: 'none', state: 'unknown_outcome', autoReplacement: 'never' },
    'Attempts with outcome null count conservatively, including across restarts. After four attempts only observation continues.'),
    s('in_flight_is_not_an_attempt', ['16.25'], [
      { t: 0, event: 'attempt_recorded', n: 1, outcome: null }, { t: 0.5, event: 'submit_response', httpStatus: 202, status: 'in_flight', retryAfterSeconds: 2 },
      { t: 2.5, event: 'transaction_status', status: 'pending' },
    ], { relayAttemptsCounted: 0, finalState: 'submitted', note: 'A confirmed non-relay frees the recorded attempt slot.' }),
    s('coordination_unavailable_is_not_an_attempt', ['16.37', '16.38'], [
      { t: 0, event: 'attempt_recorded', n: 1, outcome: null },
      { t: 0.1, event: 'submit_response', httpStatus: 503, code: 'STELLAR_COORDINATION_UNAVAILABLE', retryAfterSeconds: 5 },
      { t: 5.1, event: 'attempt_recorded', n: 1, outcome: null }, { t: 5.5, event: 'submit_response', status: 'accepted' },
    ], { relayAttemptsCounted: 1, finalState: 'submitted' }),
    s('late_success_after_timeout', ['16.7', '16.9'], [
      { t: 0, event: 'attempt_recorded', n: 1, outcome: null }, { t: 15, event: 'submit_response', httpStatus: 504, code: 'STELLAR_PROVIDER_TIMEOUT' },
      { t: 20, event: 'transaction_status', status: 'not_found' }, { t: 25, event: 'transaction_status', status: 'success', ledger: 1000125 },
    ], { states: ['pending', 'unknown_outcome', 'confirmed'], relayAttempts: 1 }),
    s('bad_auth_after_uncertain_relay_is_not_definitive', ['16.9'], [
      { t: 0, event: 'attempt_recorded', n: 1, outcome: null }, { t: 15, event: 'submit_response', httpStatus: 504, code: 'STELLAR_PROVIDER_TIMEOUT' },
      { t: 17, event: 'attempt_recorded', n: 2, outcome: null }, { t: 17.5, event: 'submit_response', status: 'rejected', resultCode: 'txBAD_AUTH', class: 'auth' },
    ], { state: 'unknown_outcome', definitiveRejection: false, nextStep: 'reconcile_status_and_sequence' }),
  ];
}

function inertnessScripts() {
  return [
    s('different_transaction_consumed_sequence', ['16.13', '16.15'], [
      { t: 0, event: 'submit_response', status: 'unknown', relayAttempted: true },
      { t: 30, event: 'transaction_status', status: 'not_found' }, { t: 30.1, ...seqObs(ENTRY_SEQUENCE, -90) },
      { t: 31, event: 'sequence_lookup', result: 'found', transactionHash: OTHER_HASH, successful: true },
    ], { states: ['unknown_outcome', 'seq_consumed', 'superseded'], originalMarkedFailed: false, lockReleased: true, showOtherTransaction: true }),
    s('superseded_entry_releases_lock', ['16.15', '16.32'], [
      { t: 0, event: 'entry_state', state: 'superseded' }, { t: 1, event: 'confirm', intentId: 'B' },
    ], { intentB: 'allowed', freshSequenceReadBeforeSigning: true }),
    s('coherent_expiry', ['16.12'], [
      { t: 0, event: 'submit_response', status: 'unknown', relayAttempted: true },
      { t: 130, event: 'transaction_status', status: 'not_found' }, { t: 130.1, ...seqObs(TX.sourceAccountSequence, 5) },
    ], { finalState: 'expired', lockReleased: true }),
    s('stale_account_new_ledger_race', ['16.12', '16.35'], [
      { t: 0, event: 'submit_response', status: 'unknown', relayAttempted: true },
      { t: 130, event: 'provider_reads', account: { sequence: TX.sourceAccountSequence, readAtLedger: 1000140 }, ledgerHeader: { sequence: 1000143, closeTimeOffsetFromMaxTime: 5 } },
      { t: 130.1, ...seqObs(TX.sourceAccountSequence, 5, false) },
    ], { state: 'unknown_outcome', expired: false, lockReleased: false, reason: 'account_read_not_bound_to_ledger_close_time' },
    'The account read comes from an older ledger than the header whose close time is past maxTime. The gateway must return STELLAR_OBSERVATION_INCOHERENT; an unrelated newer timestamp never proves expiry.'),
    s('unresolved_escalates_to_needs_review', ['16.27', '16.28', '16.14'], [
      { t: 0, event: 'entry_state', state: 'seq_consumed' },
      { t: 1, event: 'sequence_lookup', result: 'not_found_in_coverage', scanExhausted: true },
      { t: 60, event: 'recheck', result: 'no_new_evidence' }, { t: 604800, event: 'recheck', result: 'no_new_evidence' },
    ], { states: ['seq_consumed', 'unresolved', 'needs_review'], lockReleased: true, escalationAfterSeconds: 604800 }),
    s('needs_review_late_failure', ['16.29', '16.31'], [
      { t: 0, event: 'entry_state', state: 'needs_review' }, { t: 10, event: 'transaction_status', status: 'failed', ledger: 1000125, feeChargedStroops: '100' },
    ], { finalState: 'failed', feeCharged: '100' }),
    s('duplicate_intent_warning', ['16.35'], [
      { t: 0, event: 'entry_state', state: 'unresolved', summary: 'same_destination_asset_amount_memo' },
      { t: 5, event: 'confirm', intentId: 'B', summary: 'same_destination_asset_amount_memo' },
    ], { intentB: 'duplicate_intent_warning_requires_explicit_confirmation' }),
    s('unreadable_envelope_bytes', ['16.17'], [
      { t: 0, event: 'restart', envelopeBytes: 'unreadable' }, { t: 0.1, event: 'transaction_status', status: 'not_found' },
      { t: 0.2, ...seqObs(TX.sourceAccountSequence, -100) },
    ], { relayAttempts: 0, reSigned: false, reconcileWith: ['transactionHash', 'sequence'], state: 'unknown_outcome' }),
    s('reconciliation_during_rollout_pause', ['16.18', '19.18'], [
      { t: 0, event: 'policy', stellarEnabled: false }, { t: 1, event: 'transaction_status', status: 'success', ledger: 1000125 },
    ], { finalState: 'confirmed', newSendsAllowed: false }),
    s('reconciliation_during_full_maintenance', ['19.18', '19.19'], [
      { t: 0, event: 'policy', maintenance: 'full' }, { t: 1, event: 'transaction_status', status: 'pending' }, { t: 2, ...seqObs(TX.sourceAccountSequence, -60) },
    ], { statusChecksAllowed: true, relayAllowed: false, state: 'submitted' }),
    s('emergency_shutdown_stops_reconciliation', ['19.25', '22.11'], [
      { t: 0, event: 'policy', stellarEmergencyShutdown: true }, { t: 1, event: 'transaction_status', httpStatus: 503, code: 'STELLAR_EMERGENCY_SHUTDOWN' },
    ], { state: 'unchanged', lockHeld: true, automaticRequests: 'halted' }),
  ];
}

export function generateSubmission(writer) {
  writer.write(mobile('submission'), 'journal-scripts.json', {
    fixtureSet: 'submission',
    requirements: ['16.1', '16.3', '16.5', '16.6', '16.9', '16.12', '16.13', '16.15', '16.17', '16.25', '16.28', '16.34', '16.35', '26.8'],
    description:
      'Event scripts for the journal model. Relay cap: 1 initial attempt plus 3 retries of identical bytes before maxTime. ' +
      'A confirmed non-relay (202 in_flight, pre-relay 503) frees its attempt slot; an attempt whose outcome is unknown ' +
      'counts. A replacement is never signed automatically.',
    entry: entry(),
    limits: { maxRelayAttempts: MAX_RELAY_ATTEMPTS, retryBackoffSeconds: [2, 4, 8], escalationSeconds: 604800 },
    cases: [...relayScripts(), ...inertnessScripts()],
  });
}
