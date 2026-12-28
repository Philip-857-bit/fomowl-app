import '../../../models/stellar/journal.dart';
import '../../../models/stellar/network.dart';
import '../../../models/stellar/transaction.dart';

typedef OperationKey = ({String hash, int index});

/// Display-only projection. Never expose signed envelopes to the UI.
typedef HistoryRow = ({
  OperationKey key,
  DateTime time,
  StellarHistoryItem? ledgerItem,
  JournalIdentity? local,
  JournalState? pending,
  TerminalOutcome? terminal,
  BigInt? feeChargedStroops,
  bool activationReceipt,
});

typedef HistoryMerge = ({List<HistoryRow> rows, bool conflictingOperations});

HistoryMerge mergeHistory({
  required StellarNetwork network,
  required String accountId,
  required Iterable<StellarHistoryItem> items,
  required JournalSnapshot journal,
}) {
  final rows = <OperationKey, HistoryRow>{};
  void add(
    JournalIdentity id,
    DateTime time, {
    JournalState? state,
    TerminalRecord? record,
  }) {
    if (id.network != network || id.source != accountId) return;
    final key = (hash: id.transactionHash, index: 0);
    rows[key] = (
      key: key,
      time: time,
      ledgerItem: null,
      local: id,
      pending: state,
      terminal: record?.outcome,
      feeChargedStroops: record?.feeChargedStroops,
      activationReceipt: false,
    );
  }

  for (final entry in journal.active) {
    add(entry.identity, entry.createdAt, state: entry.state);
  }
  for (final record in journal.archive) {
    add(record.identity, record.terminalAt, record: record);
  }
  var conflict = false;
  for (final item in items) {
    if (item.network != network) continue;
    final key = (hash: item.transactionHash, index: item.operationIndex);
    final old = rows[key];
    if (old?.ledgerItem != null) {
      if (old!.ledgerItem != item) conflict = true;
      continue;
    }
    rows[key] = (
      key: key,
      time: item.closeTime,
      ledgerItem: item,
      local: old?.local,
      pending: null,
      terminal: item.successful
          ? TerminalOutcome.confirmed
          : TerminalOutcome.failed,
      feeChargedStroops: item.feeChargedStroops,
      activationReceipt:
          item.successful &&
          item.operation == 'create_account' &&
          item.destination?.baseAccount == accountId,
    );
  }
  final sorted = rows.values.toList()
    ..sort((a, b) {
      final byDate = b.time.compareTo(a.time);
      if (byDate != 0) return byDate;
      final byHash = a.key.hash.compareTo(b.key.hash);
      return byHash != 0 ? byHash : a.key.index.compareTo(b.key.index);
    });
  return (
    rows: List<HistoryRow>.unmodifiable(sorted),
    conflictingOperations: conflict,
  );
}
