import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/journal.dart';
import 'package:fomowl_wallet/services/stellar/submission/source_lock.dart';
import 'package:fomowl_wallet/services/stellar/submission/journal_state_machine.dart';
import 'journal_samples.dart';

void main() {
  // Property 24
  test('double taps and concurrent sends serialize before signing', () async {
    final lock = SourceLock();
    final wait = Completer<void>();
    var signed = 0;
    Future<SourceBlock?> run(String id) => lock.run(
      network: network,
      source: source,
      intentId: id,
      load: () async => (active: <JournalEntry>[], archive: <TerminalRecord>[]),
      signAndPersist: () async {
        signed++;
        await wait.future;
      },
    );
    final first = run('A');
    expect(await run('A'), SourceBlock.sameIntent);
    expect(await run('B'), SourceBlock.busy);
    wait.complete();
    expect(await first, isNull);
    expect(signed, 1);
  });
  for (final row in scripts['cases']) {
    final events = row['events'] as List;
    if (events.first['event'] != 'attempt_recorded') continue;
    test(row['id'], () {
      var current = entry();
      for (final event in events) {
        final machine = JournalStateMachine(current);
        final at = now.add(Duration(milliseconds: (event['t'] * 1000).round()));
        switch (event['event']) {
          case 'attempt_recorded':
            current = machine.beginAttempt(at, hashCheckedNotFound: true);
            expect(current.attempts.last.number, event['n']);
          case 'response_lost':
            current = machine.response(RelayOutcome.unknown, at);
          case 'restart':
            current = machine.restart(at);
          case 'transaction_status':
            if (event['status'] == 'pending') {
              current = machine.pendingByHash(hash, at);
            }
            if (event['status'] == 'success') {
              expect(
                machine.applied(applied(), at).record.outcome,
                TerminalOutcome.confirmed,
              );
            }
          case 'submit_response':
            final outcome = switch (event['status']) {
              'accepted' => RelayOutcome.accepted,
              'in_flight' => RelayOutcome.notRelayed,
              'rejected' => RelayOutcome.rejected,
              _ =>
                event['code'] == 'STELLAR_COORDINATION_UNAVAILABLE'
                    ? RelayOutcome.notRelayed
                    : RelayOutcome.unknown,
            };
            current = machine.response(
              outcome,
              at,
              resultCode: event['resultCode'],
            );
        }
        expect(current.envelopeXdr, payment['envelopeXdr']);
      }
      final expected = row['expected'];
      final count =
          expected['relayAttemptsCounted'] ?? expected['relayAttempts'];
      if (count != null) expect(JournalStateMachine(current).attempts, count);
      if (expected['finalState'] == 'submitted') {
        expect(current.state, JournalState.submitted);
      }
      if (expected['state'] == 'unknown_outcome') {
        expect(current.state, JournalState.unknownOutcome);
      }
    });
  }
  test(
    'crash at any attempt, missing hash and exhausted sequence lookup never imply failure',
    () {
      for (var i = 0; i < 256; i++) {
        var current = entry();
        for (var n = 0; n < 4; n++) {
          final attempted = JournalStateMachine(
            current,
          ).beginAttempt(now, hashCheckedNotFound: true);
          final machine = JournalStateMachine(attempted);
          current = i & (1 << n) == 0
              ? machine.restart(now)
              : machine.response(RelayOutcome.unknown, now);
          expect(holdsSource(current), isTrue);
          expect(current.envelopeXdr, payment['envelopeXdr']);
        }
        final machine = JournalStateMachine(current);
        expect(
          () => machine.beginAttempt(now, hashCheckedNotFound: true),
          throwsStateError,
        );
        final at = now.add(Duration(seconds: 119 + i % 3));
        final consumed = i.isEven;
        final result = machine.observe((
          network: network,
          accountId: source,
          sequence: consumed ? sequence : sequence - BigInt.one,
          observedLedger: (sequence: 1, closeTime: at),
        ), at);
        if (consumed) {
          final taken = (result as OpenEntry).entry;
          expect(taken.state, JournalState.sequenceConsumed);
          final unresolved = JournalStateMachine(taken).lookupExhausted(at);
          expect(holdsSource(unresolved), isFalse);
          final review = JournalStateMachine(
            unresolved,
          ).escalate(at.add(const Duration(days: 7)));
          expect(review.state, JournalState.needsReview);
          final late = JournalStateMachine(
            review,
          ).applied(applied(success: false), at.add(const Duration(days: 8)));
          expect(late.record.outcome, TerminalOutcome.failed);
          expect(late.record.feeChargedStroops, BigInt.from(100));
          expect(
            JournalStateMachine(review)
                .applied(applied(tx: 'a' * 64), at, bySequence: true)
                .record
                .outcome,
            TerminalOutcome.superseded,
          );
        } else if (i % 3 == 2) {
          expect(
            (result as FinishedEntry).record.outcome,
            TerminalOutcome.expired,
          );
        } else {
          expect(holdsSource((result as OpenEntry).entry), isTrue);
        }
      }
    },
  );
  test('clean rejection stays observable; late success corrects it', () {
    final attempt = JournalStateMachine(
      entry(),
    ).beginAttempt(now, hashCheckedNotFound: false);
    final rejected = JournalStateMachine(
      attempt,
    ).response(RelayOutcome.rejected, now, resultCode: 'txBAD_AUTH');
    expect(rejected.state, JournalState.rejected);
    expect(holdsSource(rejected), isTrue);
    expect(
      JournalStateMachine(rejected).applied(applied(), now).record.outcome,
      TerminalOutcome.confirmed,
    );
  });
}
