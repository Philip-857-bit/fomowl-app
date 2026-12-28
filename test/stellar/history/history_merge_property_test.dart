import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/journal.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/stellar/transaction.dart';
import 'package:fomowl_wallet/services/stellar/history/stellar_history_merge.dart';
import 'package:fomowl_wallet/services/stellar/history/stellar_history_codec.dart';
import '../submission/journal_samples.dart';

final historyPage = (fixture('contract/activity-history')['cases'] as List)
    .firstWhere((r) => r['operationId'] == 'postHistory')['body'];
void main() {
  // Property 30
  test(
    '256 overlapping pages and journal snapshots keep exactly one row per operation',
    () {
      final rng = Random(30);
      final raw = historyPage['items'][0];
      for (var i = 0; i < 256; i++) {
        final n = rng.nextInt(8) + 1;
        final items = List.generate(
          n,
          (index) => decodeHistoryItem(network, {
            ...raw as Map<String, dynamic>,
            'transactionHash': hash,
            'operationIndex': index,
            'successful': i.isEven,
          }),
        );
        final journal = (
          active: [
            entry(),
            entry(n: 1),
            entry(n: 2, net: StellarNetwork.pubnet),
          ],
          archive: <TerminalRecord>[
            (
              identity: entry().identity,
              outcome: TerminalOutcome.reviewed,
              alternate: null,
              terminalAt: now,
              feeChargedStroops: null,
            ),
          ],
        );
        HistoryMerge run(List<StellarHistoryItem> page) => mergeHistory(
          network: network,
          accountId: source,
          items: page,
          journal: journal,
        );
        final once = run(items);
        final repeated = run([...items, ...items]..shuffle(rng));
        expect(repeated.conflictingOperations, isFalse);
        expect(repeated.rows, once.rows);
        expect(once.rows, hasLength(n + 1));
        expect(once.rows.map((r) => r.key).toSet(), hasLength(n + 1));
        final first = once.rows.singleWhere(
          (r) => r.key.hash == hash && r.key.index == 0,
        );
        expect(first.pending, isNull);
        expect(
          first.terminal,
          i.isEven ? TerminalOutcome.confirmed : TerminalOutcome.failed,
        );
        expect(first.feeChargedStroops, BigInt.from(100));
      }
    },
  );
  test(
    'conflicting duplicate operation keys are flagged; activation receipts are distinct',
    () {
      final raw = historyPage['items'][0] as Map<String, dynamic>;
      final receipt = decodeHistoryItem(network, {
        ...raw,
        'type': 'create_account',
        'destination': source,
      });
      final result = mergeHistory(
        network: network,
        accountId: source,
        items: [receipt, decodeHistoryItem(network, raw)],
        journal: (active: [], archive: []),
      );
      expect(result.conflictingOperations, isTrue);
      expect(result.rows.single.activationReceipt, isTrue);
    },
  );
}
