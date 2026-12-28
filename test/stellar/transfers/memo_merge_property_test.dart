import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_memo_policy.dart';
import 'memo_samples.dart';

void main() {
  // Property 20
  for (final row in preflight.where((r) => r.containsKey('inputs'))) {
    test(row['id'], () {
      final inputs = row['inputs'] as List;
      final destination = parsedDestination(inputs.first['destination']);
      final result = mergeMemos(
        destination,
        inputs.map((i) => parsedMemo(i['memo'], i['source'])),
      );
      expect(
        result.block,
        row['expected']['decision'] == 'stop'
            ? MemoBlock.conflict
            : MemoBlock.muxedWithMemo,
      );
    });
  }
  test(
    '256 combinations preserve exact type, whitespace, value and selected origin',
    () {
      const destination = StellarDestination.account('G');
      for (var i = 0; i < 256; i++) {
        final text = MemoInput(StellarMemoType.text, '00$i', MemoOrigin.qr);
        final other = MemoInput(
          i.isEven ? StellarMemoType.text : StellarMemoType.id,
          i % 4 == 2 ? '00$i ' : '00$i',
          MemoOrigin.provider,
        );
        final result = mergeMemos(destination, [text, other]);
        expect(result.block, i % 4 == 0 ? null : MemoBlock.conflict);
        expect(
          mergeMemos(destination, [text, other], choice: other).memo,
          same(other),
        );
        expect(
          mergeMemos(destination, [text], choice: other).block,
          MemoBlock.conflict,
        );
        expect(
          mergeMemos(StellarDestination.muxed('M', 'G', '0'), [
            text,
            other,
          ], choice: other).block,
          MemoBlock.muxedWithMemo,
        );
      }
    },
  );
}
