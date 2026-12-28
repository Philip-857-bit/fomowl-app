import 'dart:io';
import 'dart:convert';
import 'package:fomowl_wallet/models/stellar/journal.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/stellar/transaction.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/services/stellar/submission/submission_evidence.dart';

dynamic fixture(String path) => jsonDecode(
  File('test/fixtures/stellar/acceptance/$path.json').readAsStringSync(),
);
final scripts = fixture('submission/journal-scripts');
final sample = scripts['entry'];
final payment = fixture(
  'envelopes/canonical-testnet',
)['cases'].firstWhere((row) => row['id'] == 'payment_xlm');
final maxTime = BigInt.parse(sample['maxTime']);
final now = DateTime.fromMillisecondsSinceEpoch(
  (maxTime.toInt() - 120) * 1000,
  isUtc: true,
);
final source = sample['source'] as String;
final hash = sample['transactionHash'] as String;
final sequence = BigInt.parse(sample['sequence']);
const network = StellarNetwork.testnet;
final target = payment['intent']['destination'] as String;
StellarSummary summary({
  String? destination,
  int amount = 1,
  StellarAsset asset = StellarAsset.native,
}) => (
  operation: StellarOperation.payment,
  destination: StellarDestination.account(destination ?? target),
  amountOrLimit: BigInt.from(amount),
  asset: asset,
  memo: MemoInput(StellarMemoType.none, '', MemoOrigin.manual),
);

JournalEntry entry({
  int n = 0,
  JournalState state = JournalState.pending,
  String? envelope,
  StellarNetwork net = network,
  StellarSummary? details,
}) => JournalEntry(
  identity: (
    intentId: 'id$n',
    network: net,
    source: source,
    sequence: sequence + BigInt.from(n),
    transactionHash: n == 0 ? hash : n.toRadixString(16).padLeft(64, '0'),
    summary: details ?? summary(),
  ),
  envelopeXdr: envelope ?? payment['envelopeXdr'],
  maxTime: maxTime,
  state: state,
  attempts: const [],
  createdAt: now,
  updatedAt: now,
);
AppliedTransaction applied({bool success = true, String? tx, int n = 0}) => (
  network: network,
  source: source,
  sequence: sequence + BigInt.from(n),
  hash: tx ?? entry(n: n).identity.transactionHash,
  successful: success,
  feeChargedStroops: BigInt.from(100),
);
