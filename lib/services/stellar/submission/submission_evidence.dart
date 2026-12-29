import '../../../models/stellar/account.dart';
import '../../../models/stellar/journal.dart';
import '../../../models/stellar/network.dart';

enum SequenceEvidence { insufficient, consumed, expired, absentAfterExpiry }

/// SequenceObservation is only constructed from a coherent gateway response.
SequenceEvidence classifySequence(
  JournalEntry entry,
  SequenceObservation observation,
) {
  final id = entry.identity;
  if (observation.network != id.network ||
      observation.accountId != id.source ||
      observation.observedLedger.sequence <= 0) {
    return SequenceEvidence.insufficient;
  }
  final sequence = observation.sequence;
  if (sequence != null && sequence >= id.sequence) {
    return SequenceEvidence.consumed;
  }
  final close = BigInt.from(
    observation.observedLedger.closeTime.millisecondsSinceEpoch ~/ 1000,
  );
  if (close <= entry.maxTime) return SequenceEvidence.insufficient;
  return sequence == null
      ? SequenceEvidence.absentAfterExpiry
      : SequenceEvidence.expired;
}

bool definitiveRejection(String code, Iterable<RelayAttempt> earlier) {
  if (code == 'txMALFORMED') return true;
  return const {
        'txBAD_AUTH',
        'txBAD_AUTH_EXTRA',
        'txNOT_SUPPORTED',
      }.contains(code) &&
      earlier.every((a) => a.outcome == RelayOutcome.notRelayed);
}

typedef AppliedTransaction = ({
  StellarNetwork network,
  String source,
  BigInt sequence,
  String hash,
  bool successful,
  BigInt feeChargedStroops,
});
