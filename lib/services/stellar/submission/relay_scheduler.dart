import '../../../models/stellar/journal.dart';
import '../network/codecs/schema.dart';
import '../network/stellar_error_mapper.dart';
import 'journal_state_machine.dart';
import 'journal_store.dart';

enum RelayMode { shutdown, observeOnly, enabled }

/// No signing dependency. The persisted attempt is committed and read back
/// before dispatch. An interrupted call consumes its slot on recovery.
class RelayScheduler {
  final JournalStore store;
  final DateTime Function() clock;
  final RelayMode Function() mode;
  final Future<Wire> Function(JournalEntry) submit;
  RelayScheduler(this.store, this.clock, this.mode, this.submit);

  static bool beforeExpiry(JournalEntry e, DateTime now) =>
      BigInt.from(now.millisecondsSinceEpoch ~/ 1000) < e.maxTime;

  static DateTime due(JournalEntry e) {
    final count = JournalStateMachine(e).attempts;
    final seconds = count == 0 ? 2 : 1 << count.clamp(1, 3);
    final backoff = e.updatedAt.add(Duration(seconds: seconds));
    final retry = e.retryAt;
    return retry != null && retry.isAfter(backoff) ? retry : backoff;
  }

  Future<void> relay(JournalEntry e, {required bool hashMissing}) async {
    final now = clock();
    if (mode() != RelayMode.enabled ||
        !beforeExpiry(e, now) ||
        e.envelopeXdr.isEmpty ||
        (e.state == JournalState.unknownOutcome && now.isBefore(due(e)))) {
      return;
    }
    final machine = JournalStateMachine(e);
    if (machine.attempts >= 4) return;
    final attempt = machine.beginAttempt(now, hashCheckedNotFound: hashMissing);
    await store.apply(e, OpenEntry(attempt));
    RelayOutcome outcome = RelayOutcome.unknown;
    String? code;
    int? delay;
    try {
      if (mode() != RelayMode.enabled || !beforeExpiry(e, clock())) {
        outcome = RelayOutcome.notRelayed;
      } else {
        final data = await submit(attempt);
        if (data['transactionHash'] == e.identity.transactionHash) {
          delay = data['retryAfterSeconds'] as int?;
          code = data['resultCode'] as String?;
          outcome = switch (data['status']) {
            'accepted' => RelayOutcome.accepted,
            'duplicate' => RelayOutcome.duplicate,
            'in_flight' => RelayOutcome.notRelayed,
            'rejected' => RelayOutcome.rejected,
            'unknown' when data['relayAttempted'] == false =>
              RelayOutcome.notRelayed,
            _ => RelayOutcome.unknown,
          };
        }
      }
    } on StellarGatewayError catch (error) {
      delay = error.retryAfterSeconds;
      if (!error.uncertain) outcome = RelayOutcome.notRelayed;
    } catch (_) {
      // An unclassified transport error must never free an attempt.
      outcome = RelayOutcome.unknown;
    }
    final at = clock();
    final result = JournalStateMachine(attempt).response(
      outcome,
      at,
      resultCode: code,
      retryAt: delay == null
          ? null
          : at.add(Duration(seconds: delay.clamp(1, 2147483647))),
    );
    await store.apply(attempt, OpenEntry(result));
  }
}
