import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_memo_policy.dart';
import '../account/reserve_samples.dart';
import 'memo_samples.dart';

MemoFlag flag(dynamic v) => switch (v) {
  'required' => MemoFlag.required,
  'not_set' => MemoFlag.notSet,
  _ => MemoFlag.unavailable,
};
void main() {
  // Property 21
  for (final row in preflight.where((r) => r.containsKey('steps'))) {
    test(row['id'], () {
      final steps = row['steps'] as List;
      final first = steps.first;
      final result = paymentMemo(
        destination: parsedDestination(first['destination']),
        inputs: [parsedMemo(first['memo'])],
        now: now,
        flag: flag(steps.last['memoRequired']),
        observation: observed(first['ageSeconds'] ?? 0),
        confirmedFlag: steps.length > 1 ? flag(first['memoRequired']) : null,
        acknowledged: steps.any(
          (s) => s['event'] == 'user_acknowledges_memo_warning',
        ),
      );
      expect(result.block, switch (row['expected']['reason']) {
        'memo_required' => MemoBlock.required,
        'memo_required_empty_text' => MemoBlock.emptyText,
        'memo_required_status_unavailable' => MemoBlock.unavailable,
        'memo_required_status_stale' => MemoBlock.stale,
        'exchanges_often_require_memo' => MemoBlock.acknowledgement,
        null => null,
        _ => fail('Unknown decision'),
      });
      if (row['expected']['requiresNewConfirmation'] == true) {
        expect(result.reconfirm, isTrue);
      }
    });
  }
  test('all flag, freshness, address, acknowledgement and memo cases', () {
    for (var i = 0; i < 256; i++) {
      final f = MemoFlag.values[i % 3];
      final mux = i & 4 != 0;
      final ack = i & 8 != 0;
      final stale = i & 16 != 0;
      final type = StellarMemoType.values[(i >> 5) % 5];
      final memo = MemoInput(type, switch (type) {
        StellarMemoType.none => '',
        StellarMemoType.text => i.isEven ? '' : ' ',
        StellarMemoType.id => '0',
        _ => 'ab' * 32,
      }, MemoOrigin.manual);
      final result = paymentMemo(
        destination: mux
            ? StellarDestination.muxed('M', 'G', '42')
            : const StellarDestination.account('G'),
        inputs: [memo],
        flag: f,
        observation: observed(stale ? 31 : 30),
        now: now,
        acknowledged: ack,
      );
      final allowed = mux
          ? type == StellarMemoType.none
          : !stale &&
                f != MemoFlag.unavailable &&
                (f == MemoFlag.required
                    ? memo.value.isNotEmpty
                    : ack || type != StellarMemoType.none);
      expect(result.block == null, allowed, reason: 'mask $i');
    }
  });
}
