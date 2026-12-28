import '../../../models/stellar/journal.dart';
import '../../../models/stellar/transaction.dart';

/// Different memo, fee, sequence or intent IDs cannot rule out a repeat payment.
bool duplicateIntentWarning(
  StellarTransactionIntent next,
  Iterable<JournalEntry> active,
) => active.any((entry) {
  if (!const {
    JournalState.unresolved,
    JournalState.needsReview,
    JournalState.rejected,
  }.contains(entry.state)) {
    return false;
  }
  final prior = entry.identity;
  final a = prior.summary;
  final b = next.summary;
  return prior.network == next.network &&
      prior.source == next.source &&
      a.destination?.address == b.destination?.address &&
      a.destination?.baseAccount == b.destination?.baseAccount &&
      a.destination?.muxedId == b.destination?.muxedId &&
      a.asset == b.asset &&
      a.amountOrLimit == b.amountOrLimit;
});
