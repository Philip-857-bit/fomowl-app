import '../../../models/stellar/account.dart';
import '../../../models/stellar/journal.dart';
import '../../../models/stellar/values.dart';
import 'source_lock.dart';
import 'submission_evidence.dart';

sealed class JournalTransition {
  const JournalTransition();
}

final class OpenEntry extends JournalTransition {
  final JournalEntry entry;
  const OpenEntry(this.entry);
}

final class FinishedEntry extends JournalTransition {
  final TerminalRecord record;
  final AppliedTransaction? alternate;
  const FinishedEntry(this.record, {this.alternate});
}

/// Pure transitions. Persistence must succeed before dispatching an attempt.
class JournalStateMachine {
  final JournalEntry entry;
  const JournalStateMachine(this.entry);
  JournalState get state => entry.state;
  int get attempts =>
      entry.attempts.where((a) => a.outcome != RelayOutcome.notRelayed).length;

  JournalEntry _change(
    JournalState next,
    DateTime now, {
    List<RelayAttempt>? history,
    DateTime? retryAt,
    int? lookupMisses,
  }) => JournalEntry(
    identity: entry.identity,
    envelopeXdr: entry.envelopeXdr,
    maxTime: entry.maxTime,
    state: next,
    attempts: history ?? entry.attempts,
    retryAt: retryAt,
    lookupMisses: lookupMisses ?? entry.lookupMisses,
    createdAt: entry.createdAt,
    updatedAt: now,
    unresolvedSince:
        entry.unresolvedSince ?? (next == JournalState.unresolved ? now : null),
  );

  FinishedEntry _finish(
    TerminalOutcome outcome,
    DateTime now, {
    BigInt? fee,
    AppliedTransaction? alternate,
  }) => FinishedEntry((
    identity: entry.identity,
    outcome: outcome,
    terminalAt: now,
    alternate: alternate == null
        ? null
        : (
            hash: alternate.hash,
            successful: alternate.successful,
            fee: alternate.feeChargedStroops,
          ),
    feeChargedStroops: fee,
  ), alternate: alternate);

  bool get awaitingResponse =>
      entry.attempts.isNotEmpty && entry.attempts.last.outcome == null;

  JournalEntry restart(DateTime now) {
    if (!holdsSource(entry) || state == JournalState.rejected) return entry;
    if (awaitingResponse) return response(RelayOutcome.unknown, now);
    if (entry.envelopeXdr.isEmpty) {
      return _change(JournalState.unknownOutcome, now);
    }
    return entry;
  }

  JournalEntry beginAttempt(DateTime now, {required bool hashCheckedNotFound}) {
    final seconds = BigInt.from(now.millisecondsSinceEpoch ~/ 1000);
    if ((state != JournalState.pending &&
            state != JournalState.unknownOutcome) ||
        (state == JournalState.unknownOutcome && !hashCheckedNotFound) ||
        awaitingResponse ||
        attempts >= 4 ||
        seconds >= entry.maxTime ||
        entry.envelopeXdr.isEmpty) {
      throw StateError('Stellar relay not permitted');
    }
    return _change(
      state,
      now,
      history: [
        ...entry.attempts,
        (number: attempts + 1, startedAt: now, outcome: null),
      ],
    );
  }

  JournalEntry response(
    RelayOutcome outcome,
    DateTime now, {
    String? resultCode,
    DateTime? retryAt,
  }) {
    if (!awaitingResponse ||
        !(state == JournalState.pending ||
            state == JournalState.unknownOutcome)) {
      throw StateError('No open Stellar attempt');
    }
    final history = entry.attempts.toList();
    final last = history.removeLast();
    final next = switch (outcome) {
      RelayOutcome.accepted || RelayOutcome.duplicate => JournalState.submitted,
      RelayOutcome.rejected
          when definitiveRejection(resultCode ?? '', history) =>
        JournalState.rejected,
      _ => JournalState.unknownOutcome,
    };
    if (outcome != RelayOutcome.notRelayed) {
      history.add((
        number: last.number,
        startedAt: last.startedAt,
        outcome: outcome,
      ));
    }
    return _change(next, now, history: history, retryAt: retryAt);
  }

  JournalEntry cachedMalformed(DateTime now) =>
      holdsSource(entry) ? _change(JournalState.rejected, now) : entry;

  JournalEntry pendingByHash(String hash, DateTime now) {
    if (hash != entry.identity.transactionHash ||
        !holdsSource(entry) ||
        state == JournalState.rejected) {
      return entry;
    }
    return _change(JournalState.submitted, now);
  }

  JournalTransition observe(SequenceObservation observation, DateTime now) {
    if (!holdsSource(entry)) return OpenEntry(entry);
    final evidence = classifySequence(entry, observation);
    if (evidence == SequenceEvidence.insufficient) return OpenEntry(entry);
    if (evidence == SequenceEvidence.consumed) {
      return OpenEntry(_change(JournalState.sequenceConsumed, now));
    }
    if (state == JournalState.rejected) {
      return _finish(TerminalOutcome.rejected, now);
    }
    if (evidence == SequenceEvidence.expired) {
      return _finish(TerminalOutcome.expired, now);
    }
    return OpenEntry(_change(JournalState.unresolved, now));
  }

  JournalEntry retryLookup(DateTime now, DateTime retryAt) {
    if (state != JournalState.sequenceConsumed || entry.lookupMisses >= 3) {
      throw StateError('Invalid sequence retry');
    }
    return _change(
      state,
      now,
      lookupMisses: entry.lookupMisses + 1,
      retryAt: retryAt,
    );
  }

  JournalEntry lookupExhausted(DateTime now) {
    if (state != JournalState.sequenceConsumed) return entry;
    return _change(JournalState.unresolved, now);
  }

  JournalEntry escalate(DateTime now) {
    final since = entry.unresolvedSince;
    if (state != JournalState.unresolved ||
        since == null ||
        now.difference(since) < const Duration(days: 7)) {
      return entry;
    }
    return _change(JournalState.needsReview, now);
  }

  FinishedEntry markReviewed(DateTime now) {
    if (state != JournalState.needsReview) {
      throw StateError('Review not available');
    }
    return _finish(TerminalOutcome.reviewed, now);
  }

  FinishedEntry applied(
    AppliedTransaction evidence,
    DateTime now, {
    bool bySequence = false,
  }) {
    final id = entry.identity;
    if (evidence.network != id.network ||
        evidence.source != id.source ||
        evidence.sequence != id.sequence ||
        evidence.feeChargedStroops.isNegative ||
        evidence.feeChargedStroops > StellarNumbers.maxI64 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(evidence.hash)) {
      throw StateError('Unrelated Stellar observation');
    }
    if (evidence.hash != id.transactionHash) {
      if (!bySequence) throw StateError('Unexpected Stellar hash');
      return _finish(TerminalOutcome.superseded, now, alternate: evidence);
    }
    return _finish(
      evidence.successful ? TerminalOutcome.confirmed : TerminalOutcome.failed,
      now,
      fee: evidence.feeChargedStroops,
    );
  }
}
