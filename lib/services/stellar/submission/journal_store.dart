import 'dart:convert';
import '../../../models/stellar/journal.dart';
import '../../../models/stellar/network.dart';
import '../account/stellar_account_store.dart';
import 'journal_codec.dart';
import 'journal_state_machine.dart';
import 'source_lock.dart';

class JournalStore {
  final StellarAccountStore _accounts;
  final String _wallet;
  final Object _generation;
  final JournalCodec _codec;
  JournalStore(this._accounts, this._wallet, StellarNetwork network)
    : _generation = _accounts.capture(_wallet),
      _codec = JournalCodec(network);

  bool get sessionActive => identical(_generation, _accounts.capture(_wallet));

  bool matchesWallet(String wallet, StellarNetwork network) =>
      _wallet.trim().toLowerCase() == wallet.trim().toLowerCase() &&
      _codec.network == network;

  static const activeBytes = 128 * 1024, archiveBytes = 512 * 1024;
  static const activeCount = 32, archiveCount = 2000;
  static const retention = Duration(days: 90);

  List<T> _decode<T>(
    String? raw,
    T Function(String) parse,
    int count,
    int bytes,
  ) {
    if (raw == null) return [];
    try {
      if (utf8.encode(raw).length > bytes) throw const FormatException();
      final rows = jsonDecode(raw) as List;
      if (rows.length > count) throw const FormatException();
      return rows.map((row) => parse(jsonEncode(row))).toList();
    } catch (_) {
      throw const FormatException('Unreadable Stellar journal');
    }
  }

  Future<T> _access<T>(
    Future<T> Function(
      List<JournalEntry>,
      List<TerminalRecord>,
      Future<void> Function(bool, String),
    )
    action,
  ) => _accounts.withJournal(_wallet, _generation, _codec.network, (
    read,
    write,
  ) async {
    final active = _decode(
      await read(false),
      _codec.decode,
      activeCount,
      activeBytes,
    );
    final archive = _decode(
      await read(true),
      _codec.terminal,
      archiveCount,
      archiveBytes,
    );
    // Archive is committed first. Recover a crash before active deletion.
    final before = active.length;
    active.removeWhere(
      (a) => archive.any((r) => _same(r.identity, a.identity)),
    );
    if (before != active.length) await _save(active, write);
    return action(active, archive, write);
  });

  bool _same(JournalIdentity a, JournalIdentity b) =>
      a.intentId == b.intentId &&
      a.source == b.source &&
      a.sequence == b.sequence &&
      a.transactionHash == b.transactionHash &&
      a.network == b.network;

  Future<void> _save(
    List<JournalEntry> active,
    Future<void> Function(bool, String) write,
  ) async {
    final raw = '[${active.map(_codec.encode).join(',')}]';
    if (active.length > activeCount || utf8.encode(raw).length > activeBytes) {
      throw StateError('Stellar journal full');
    }
    await write(false, raw);
  }

  Future<JournalSnapshot> snapshot() => _access(
    (active, archive, _) async => (
      active: List<JournalEntry>.unmodifiable(active),
      archive: List<TerminalRecord>.unmodifiable(archive),
    ),
  );

  Future<void> insert(JournalEntry entry) => _access((
    active,
    archive,
    write,
  ) async {
    final id = entry.identity;
    if (entry.state != JournalState.pending ||
        entry.attempts.isNotEmpty ||
        id.network != _codec.network ||
        entry.envelopeXdr.isEmpty ||
        _codec.encode(_codec.decode(_codec.encode(entry))) !=
            _codec.encode(entry)) {
      throw StateError('Invalid new Stellar entry');
    }
    if (active.any((a) => holdsSource(a) && a.identity.source == id.source)) {
      throw StateError('Stellar source locked');
    }
    for (final prior in [
      ...active.map((a) => a.identity),
      ...archive.map((a) => a.identity),
    ]) {
      if (prior.intentId == id.intentId ||
          prior.transactionHash == id.transactionHash) {
        throw StateError('Duplicate Stellar entry');
      }
    }
    active.add(entry);
    await _save(active, write);
  });

  /// Compare the complete persisted entry before applying evidence. Late replies
  /// cannot overwrite another attempt or resurrect a compacted transaction.
  Future<void> apply(JournalEntry expected, JournalTransition transition) =>
      _access((active, archive, write) async {
        final index = active.indexWhere(
          (a) => _same(a.identity, expected.identity),
        );
        if (index < 0 ||
            _codec.encode(active[index]) != _codec.encode(expected)) {
          throw StateError('Stale Stellar transition');
        }
        switch (transition) {
          case OpenEntry(:final entry):
            if (_codec.fingerprint(entry.identity) !=
                    _codec.fingerprint(expected.identity) ||
                entry.maxTime != expected.maxTime ||
                entry.envelopeXdr != expected.envelopeXdr ||
                entry.attempts.length > 4) {
              throw StateError('Changed Stellar intent');
            }
            active[index] = entry;
          case FinishedEntry(:final record):
            if (_codec.fingerprint(record.identity) !=
                _codec.fingerprint(expected.identity)) {
              throw StateError('Changed Stellar identity');
            }
            archive.add(record);
            final packed = compactArchive(archive, record.terminalAt);
            if (!_decode(
              packed,
              _codec.terminal,
              archiveCount,
              archiveBytes,
            ).any((r) => _same(r.identity, expected.identity))) {
              throw StateError('Cannot safely compact Stellar record');
            }
            await write(true, packed);
            active.removeAt(index);
        }
        await _save(active, write);
      });

  String compactArchive(Iterable<TerminalRecord> entries, DateTime now) {
    final sorted =
        entries.where((r) => now.difference(r.terminalAt) <= retention).toList()
          ..sort((a, b) => b.terminalAt.compareTo(a.terminalAt));
    final rows = <String>[];
    var size = 2;
    for (final record in sorted.take(archiveCount)) {
      final encoded = _codec.compact(record);
      size += utf8.encode(encoded).length + (rows.isEmpty ? 0 : 1);
      if (size > archiveBytes) break;
      rows.add(encoded);
    }
    return '[${rows.join(',')}]';
  }
}
