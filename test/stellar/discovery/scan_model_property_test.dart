import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fomowl_wallet/services/stellar/discovery/stellar_catch_up_scan.dart';
import 'package:fomowl_wallet/services/stellar/discovery/stellar_index_evidence.dart';
import 'package:fomowl_wallet/services/stellar/discovery/stellar_discovery_record_store.dart';

void main() {
  test('Property 32: only adjacent confirmed negatives form the gap', () {
    final rng = Random(42);
    for (var run = 0; run < 512; run++) {
      final evidence = List.generate(
        24,
        (_) => rng.nextBool()
            ? IndexDecision.unused
            : IndexDecision.values[rng.nextInt(IndexDecision.values.length)],
      );
      final state = StellarDiscoveryRecord();
      var gap = 0;
      var checked = 0;
      while (checked < StellarCatchUpScan.limit &&
          gap < StellarCatchUpScan.gap) {
        final next = evidence[checked];
        StellarCatchUpScan.record(state, checked, next);
        gap = StellarCatchUpScan.advance(gap, next);
        checked++;
      }
      var stop = 20;
      for (var i = 5; i <= 20; i++) {
        if (evidence
            .sublist(i - 5, i)
            .every(
              (e) => e == IndexDecision.unused || e == IndexDecision.limited,
            )) {
          stop = i;
          break;
        }
      }
      expect(checked, stop);
      expect(state.recheck, {
        for (var i = 0; i < stop; i++)
          if ([
            IndexDecision.stellarPending,
            IndexDecision.bothPending,
          ].contains(evidence[i]))
            i,
      });
    }
  });
  test(
    'recheck survives restart and resolving legacy alone keeps Stellar pending',
    () async {
      SharedPreferences.setMockInitialValues({});
      StellarDiscoveryRecordStore store() =>
          StellarDiscoveryRecordStore(SharedPreferences.getInstance);
      final state = StellarDiscoveryRecord();
      StellarCatchUpScan.record(state, 5, IndexDecision.bothPending);
      StellarCatchUpScan.record(state, 6, IndexDecision.limited);
      StellarCatchUpScan.record(state, 5, IndexDecision.stellarPending);
      await store().saveLocked('group', state);
      final restored = await store().read('group');
      expect(restored.recheck, {5});
      expect(restored.coverageLimited, isTrue);
      expect((await store().read('other')).recheck, isEmpty);
      StellarCatchUpScan.record(restored, 5, IndexDecision.excluded);
      expect(restored.recheck, isEmpty);
    },
  );
}
