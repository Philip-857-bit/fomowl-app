import 'dart:convert';
import '../../../models/stellar/journal.dart';
import '../../../models/stellar/network.dart';
import '../../../models/stellar/transaction.dart';
import '../../../models/stellar/values.dart';

typedef _Map = Map<String, dynamic>;
DateTime _date(String value) => DateTime.parse(value).toUtc();
String _time(DateTime value) => value.toUtc().toIso8601String();

class JournalCodec {
  final StellarNetwork network;
  const JournalCodec(this.network);

  String fingerprint(JournalIdentity id) => jsonEncode(_identity(id));

  _Map _identity(JournalIdentity id) {
    final s = id.summary;
    final asset = s.asset;
    final d = s.destination;
    return {
      'network': id.network.networkKey,
      'source': id.source,
      'sequence': id.sequence.toString(),
      'hash': id.transactionHash,
      'intent': id.intentId,
      'op': s.operation.name,
      'amount': s.amountOrLimit.toString(),
      if (asset is IssuedAsset) 'asset': [asset.code, asset.issuer],
      if (d != null) 'to': [d.address, d.baseAccount, d.muxedId],
      'memo': [s.memo.type.name, s.memo.value, s.memo.origin.name],
    };
  }

  JournalIdentity _parse(_Map row) {
    final seq = StellarNumbers.stroops(row['sequence']);
    if (row['network'] != network.networkKey ||
        seq <= BigInt.zero ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(row['hash']) ||
        !RegExp(r'^G[A-Z2-7]{55}$').hasMatch(row['source']) ||
        (row['intent'] as String).isEmpty) {
      throw const FormatException();
    }
    final d = row['to'];
    final asset = row['asset'];
    final memo = row['memo'];
    return (
      network: network,
      source: row['source'] as String,
      sequence: seq,
      transactionHash: row['hash'] as String,
      intentId: row['intent'] as String,
      summary: (
        operation: StellarOperation.values.byName(row['op']),
        destination: d == null
            ? null
            : d[2] == null
            ? StellarDestination.account(d[0])
            : StellarDestination.muxed(d[0], d[1], d[2]),
        asset: asset == null
            ? StellarAsset.native
            : IssuedAsset(asset[0], asset[1]),
        amountOrLimit: StellarNumbers.stroops(row['amount']),
        memo: MemoInput(
          StellarMemoType.values.byName(memo[0]),
          memo[1],
          MemoOrigin.values.byName(memo[2]),
        ),
      ),
    );
  }

  String encode(JournalEntry entry) => jsonEncode({
    ..._identity(entry.identity),
    'state': entry.state.name,
    'misses': entry.lookupMisses,
    'maxTime': entry.maxTime.toString(),
    'envelope': entry.envelopeXdr,
    'created': _time(entry.createdAt),
    'updated': _time(entry.updatedAt),
    if (entry.retryAt != null) 'retryAt': _time(entry.retryAt!),
    if (entry.unresolvedSince != null)
      'unresolved': _time(entry.unresolvedSince!),
    'attempts': [
      for (final a in entry.attempts)
        [a.number, _time(a.startedAt), a.outcome?.name],
    ],
  });

  JournalEntry decode(String raw) {
    try {
      final row = jsonDecode(raw) as _Map;
      final state = JournalState.values.byName(row['state']);
      final attempts = <RelayAttempt>[];
      for (final a in row['attempts']) {
        if (a[0] != attempts.length + 1 ||
            attempts.length >= 4 ||
            (attempts.isNotEmpty && attempts.last.outcome == null)) {
          throw const FormatException();
        }
        attempts.add((
          number: a[0] as int,
          startedAt: _date(a[1]),
          outcome: a[2] == null ? null : RelayOutcome.values.byName(a[2]),
        ));
      }
      final until = BigInt.parse(StellarNumbers.id(row['maxTime']));
      if (until <= BigInt.zero) throw const FormatException();
      var envelope = '';
      try {
        final value = row['envelope'] as String;
        if (value.length <= 8192 &&
            base64Encode(base64Decode(value)) == value) {
          envelope = value;
        }
      } catch (_) {
        /* Preserve public identity for hash-only reconciliation. */
      }
      final misses = (row['misses'] ?? 0) as int;
      if (misses < 0 || misses > 3) throw const FormatException();
      return JournalEntry(
        lookupMisses: misses,
        identity: _parse(row),
        envelopeXdr: envelope,
        maxTime: until,
        state: state,
        attempts: attempts,
        createdAt: _date(row['created']),
        updatedAt: _date(row['updated']),
        retryAt: row['retryAt'] == null ? null : _date(row['retryAt']),
        unresolvedSince: row['unresolved'] == null
            ? null
            : _date(row['unresolved']),
      );
    } catch (_) {
      throw const FormatException('Invalid Stellar journal entry');
    }
  }

  String compact(TerminalRecord record) => jsonEncode({
    ..._identity(record.identity),
    'outcome': record.outcome.name,
    if (record.alternate case final alt?)
      'alternate': [alt.hash, alt.successful, alt.fee.toString()],
    'terminal': _time(record.terminalAt),
    if (record.feeChargedStroops != null)
      'fee': record.feeChargedStroops.toString(),
  });

  TerminalRecord terminal(String raw) {
    try {
      final row = jsonDecode(raw) as _Map;
      return (
        identity: _parse(row),
        outcome: TerminalOutcome.values.byName(row['outcome']),
        terminalAt: _date(row['terminal']),
        alternate: row['alternate'] == null
            ? null
            : (
                hash: row['alternate'][0] as String,
                successful: row['alternate'][1] as bool,
                fee: StellarNumbers.stroops(row['alternate'][2]),
              ),
        feeChargedStroops: row['fee'] == null
            ? null
            : StellarNumbers.stroops(row['fee']),
      );
    } catch (_) {
      throw const FormatException('Invalid Stellar archive entry');
    }
  }
}
