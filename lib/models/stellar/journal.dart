import 'network.dart';
import 'transaction.dart';

enum JournalState {
  pending,
  submitted,
  unknownOutcome,
  rejected,
  sequenceConsumed,
  unresolved,
  needsReview,
}

enum TerminalOutcome {
  confirmed,
  failed,
  rejected,
  expired,
  superseded,
  reviewed,
}

enum RelayOutcome { accepted, duplicate, unknown, rejected, notRelayed }

typedef RelayAttempt = ({
  int number,
  DateTime startedAt,
  RelayOutcome? outcome,
});

/// Shared identity for active and compact records. Never contains signed bytes.
typedef JournalIdentity = ({
  String intentId,
  StellarNetwork network,
  String source,
  BigInt sequence,
  String transactionHash,
  StellarSummary summary,
});

final class JournalEntry {
  final JournalIdentity identity;
  final String envelopeXdr;
  final BigInt maxTime;
  final JournalState state;
  final List<RelayAttempt> attempts;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? unresolvedSince;

  JournalEntry({
    required this.identity,
    required this.envelopeXdr,
    required this.maxTime,
    required this.state,
    required Iterable<RelayAttempt> attempts,
    required this.createdAt,
    required this.updatedAt,
    this.unresolvedSince,
  }) : attempts = List.unmodifiable(attempts);
}

typedef TerminalRecord = ({
  JournalIdentity identity,
  TerminalOutcome outcome,
  DateTime terminalAt,
  BigInt? feeChargedStroops,
});

typedef JournalSnapshot = ({
  List<JournalEntry> active,
  List<TerminalRecord> archive,
});
