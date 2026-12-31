import '../../../models/stellar/journal.dart';
import '../../../models/stellar/network.dart';
import '../../../models/stellar/transaction.dart';
import '../network/codecs/schema.dart';
import '../network/endpoints/account_client.dart';
import '../network/stellar_http_transport.dart';
import '../network/stellar_error_mapper.dart';
import '../submission/journal_store.dart';
import 'stellar_history_codec.dart';
import 'stellar_history_merge.dart';

typedef HistoryScope = ({
  String wallet,
  StellarNetwork network,
  String accountId,
});
typedef HistoryCoverage = ({int fromLedger, int toLedger, bool limited});
typedef HistoryView = ({
  HistoryScope scope,
  List<HistoryRow> rows,
  HistoryCoverage? coverage,
  bool more,
  bool olderMayBeMissing,
  bool historyUnavailable,
  bool journalUnavailable,
  bool conflictingOperations,
});

/// One pager per wallet, network and account. No balance or discovery dependency.
/// Keep the provider cursor alive by applying the display window locally.
class StellarHistoryService {
  final HistoryScope scope;
  final Future<Wire> Function(String?) _fetch;
  final JournalStore _journal;
  final DateTime Function() _clock;
  final _items = <OperationKey, StellarHistoryItem>{};
  final _seen = <String>{};
  DateTime? _cutoff;
  String? _cursor;
  HistoryCoverage? _coverage;
  bool _older = false,
      _truncated = false,
      _failed = false,
      _conflict = false,
      _disposed = false;
  Future<HistoryView>? _inflight;
  StellarHistoryService._(this.scope, this._fetch, this._journal, this._clock);

  factory StellarHistoryService({
    required StellarHttpTransport transport,
    required JournalStore store,
    required StellarNetwork network,
    required String accountId,
    DateTime Function()? clock,
  }) {
    final wallet = transport.walletIdentity;
    if (!store.matchesWallet(wallet, network)) {
      throw StateError('Stellar history scope mismatch');
    }
    return StellarHistoryService._(
      (wallet: wallet, network: network, accountId: accountId),
      (cursor) => transport.history(network, accountId, cursor: cursor),
      store,
      clock ?? DateTime.now,
    );
  }

  void dispose() {
    _disposed = true;
    _items.clear();
    _seen.clear();
  }

  void _check() {
    if (_disposed || !_journal.sessionActive) {
      throw StateError('Stellar history session closed');
    }
  }

  Future<HistoryView> refresh() => _load(true);
  Future<HistoryView> older() => _load(false);
  Future<HistoryView> _load(bool reset) {
    _check();
    return _inflight ??= _page(reset).whenComplete(() {
      _inflight = null;
    });
  }

  Future<HistoryView> _page(bool reset) async {
    if (!reset) {
      final reveal =
          !_older &&
          _cutoff != null &&
          _items.values.any((i) => i.closeTime.isBefore(_cutoff!));
      _older = true;
      if (reveal || _cursor == null) return view();
    }
    final cursor = reset ? null : _cursor;
    try {
      final data = await _fetch(cursor);
      _check();
      final raw = data['coverage'] as Wire;
      final coverage = (
        fromLedger: raw['fromLedger'] as int,
        toLedger: raw['toLedger'] as int,
        limited: raw['coverageLimited'] as bool,
      );
      final incoming = (data['items'] as List)
          .cast<Wire>()
          .map((v) => decodeHistoryItem(scope.network, v))
          .toList();
      final next = data['nextCursor'] as String?;
      if (next != null &&
          (!RegExp(r'^[0-9]{1,32}(?:-[0-9]{1,31})?$').hasMatch(next) ||
              (!reset && _seen.contains(next)))) {
        throw const FormatException('Invalid history cursor');
      }
      if (reset) {
        _items.clear();
        _seen.clear();
        _older = false;
        _conflict = false;
        _cutoff = _clock().toUtc().subtract(const Duration(days: 90));
      }
      for (final item in incoming) {
        final key = (hash: item.transactionHash, index: item.operationIndex);
        if (_items.putIfAbsent(key, () => item) != item) _conflict = true;
      }
      if (next != null) _seen.add(next);
      _cursor = next;
      _coverage = coverage;
      _truncated = data['truncated'] == true || coverage.limited;
      _failed = false;
    } on StellarGatewayError catch (error) {
      _check();
      if (error.status == 404 ||
          error.code == 'STELLAR_ACCOUNT_NOT_FOUND' ||
          error.code == 'ACCOUNT_NOT_FOUND') {
        _items.clear();
        _cursor = null;
        _truncated = false;
        _failed = false;
      } else {
        _failed = true;
      }
    } catch (_) {
      _check();
      _failed = true;
    }
    return view();
  }

  /// Retry the journal independently. Never clear, repair or grant permission
  /// to sign based on history when secure storage is unreadable.
  Future<HistoryView> view() async {
    _check();
    var damaged = false;
    JournalSnapshot journal;
    try {
      journal = await _journal.snapshot();
    } catch (_) {
      damaged = true;
      journal = (active: <JournalEntry>[], archive: <TerminalRecord>[]);
    }
    _check();
    final merged = mergeHistory(
      network: scope.network,
      accountId: scope.accountId,
      items: _items.values,
      journal: journal,
    );
    final all = merged.rows;
    final visible = _older || _cutoff == null
        ? all
        : all
              .where(
                (row) => row.pending != null || !row.time.isBefore(_cutoff!),
              )
              .toList();
    return (
      scope: scope,
      rows: List<HistoryRow>.unmodifiable(visible),
      coverage: _coverage,
      more: _cursor != null || visible.length != all.length,
      olderMayBeMissing: !_failed && (_truncated || _conflict),
      historyUnavailable: _failed,
      journalUnavailable: damaged,
      conflictingOperations: _conflict,
    );
  }
}
