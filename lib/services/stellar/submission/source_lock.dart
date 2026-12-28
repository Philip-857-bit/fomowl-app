import '../../../models/stellar/journal.dart';
import '../../../models/stellar/network.dart';

bool holdsSource(JournalEntry entry) => switch (entry.state) {
  JournalState.pending ||
  JournalState.unknownOutcome ||
  JournalState.submitted ||
  JournalState.rejected => true,
  JournalState.sequenceConsumed ||
  JournalState.unresolved ||
  JournalState.needsReview => false,
};

enum SourceBlock { sameIntent, busy }

/// Share one lock across signing coordinators. Claim before reading sequence.
/// The persisted journal remains authoritative across restart and unlock.
class SourceLock {
  static final _owners = <(StellarNetwork, String), String>{};

  Future<SourceBlock?> run({
    required StellarNetwork network,
    required String source,
    required String intentId,
    required Future<JournalSnapshot> Function() load,
    required Future<void> Function() signAndPersist,
  }) async {
    final key = (network, source);
    final owner = _owners[key];
    if (owner != null) {
      return owner == intentId ? SourceBlock.sameIntent : SourceBlock.busy;
    }
    _owners[key] = intentId;
    try {
      final entries = await load();
      if (entries.archive.any(
        (r) => r.identity.intentId == intentId && r.identity.network == network,
      )) {
        return SourceBlock.sameIntent;
      }
      for (final entry in entries.active) {
        final id = entry.identity;
        if (id.network != network || id.source != source) continue;
        if (id.intentId == intentId) return SourceBlock.sameIntent;
        if (holdsSource(entry)) return SourceBlock.busy;
      }
      await signAndPersist();
      return null;
    } finally {
      _owners.remove(key);
    }
  }
}
