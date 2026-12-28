import 'dart:convert';
import '../../../models/stellar/network.dart';
import '../../../models/stellar/transaction.dart';
import '../../../models/stellar/values.dart';
import '../network/codecs/schema.dart';

StellarHistoryItem decodeHistoryItem(StellarNetwork network, Wire row) {
  HistoryAddress address(String field) {
    final id = row['${field}MuxedId'];
    return (
      baseAccount: row[field] as String,
      muxedId: id == null ? null : StellarNumbers.id(id),
    );
  }

  final asset = row['asset'];
  final memo = row['memoValue'] as String?;
  final raw = row['memoValueBase64'] as String?;
  final kind = row['memoType'] == 'return'
      ? StellarMemoType.returnHash
      : StellarMemoType.values.byName(row['memoType']);
  if (kind == StellarMemoType.id) StellarNumbers.id(memo!);
  if (raw != null && base64Decode(raw).length > 28) {
    throw const FormatException('Invalid text memo');
  }
  if (kind == StellarMemoType.text &&
      memo != null &&
      utf8.encode(memo).length > 28) {
    throw const FormatException('Invalid text memo');
  }
  return (
    network: network,
    transactionHash: row['transactionHash'] as String,
    operationIndex: row['operationIndex'] as int,
    operation: row['type'] as String,
    ledger: row['ledger'] as int,
    closeTime: DateTime.parse(row['closeTime']).toUtc(),
    successful: row['successful'] as bool,
    feeChargedStroops: StellarNumbers.stroops(row['feeChargedStroops']),
    source: address('source'),
    destination: row['destination'] == null ? null : address('destination'),
    asset: asset == 'native'
        ? StellarAsset.native
        : IssuedAsset(asset['code'], asset['issuer']),
    amountStroops: row['amountStroops'] == null
        ? null
        : StellarNumbers.stroops(row['amountStroops']),
    memoType: kind,
    memoValue: memo,
    memoValueBase64: raw,
  );
}
