import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/services/stellar/discovery/stellar_catch_up_scan.dart';
import 'package:fomowl_wallet/services/stellar/discovery/stellar_index_evidence.dart';
import 'package:fomowl_wallet/services/stellar/discovery/stellar_discovery_probe.dart';

void main() {
  final data = jsonDecode(
    File(
      'test/fixtures/stellar/acceptance/discovery/scenarios.json',
    ).readAsStringSync(),
  );
  for (final row in data['cases']) {
    test(row['id'] as String, () {
      final evidence = row['evidence'] as Map;
      final expected = row['expected'] as Map;
      final used = <int>[];
      final retry = <int, List<String>>{};
      var gap = 0;
      var i = 0;
      for (
        ;
        i < StellarCatchUpScan.limit && gap < StellarCatchUpScan.gap;
        i++
      ) {
        final input = (evidence['$i'] ?? {}) as Map;
        final failed = [
          for (final entry in input.entries)
            if (entry.value == 'failed') entry.key as String,
        ];
        final legacy = input.containsValue('used')
            ? LegacyEvidence.positive
            : failed.isEmpty
            ? LegacyEvidence.negative
            : LegacyEvidence.pending;
        final stellar = row['stellarAdmitted'] == true
            ? StellarDiscoveryProbe.parse([
                {
                  'accountId': 'G',
                  'existence': 'not_found',
                  'history': 'no_activity_proven',
                  ...?input['stellar'] as Map?,
                },
              ], 'G')
            : null;
        final decision = evaluateIndex(
          saved: row['alreadySaved']?.contains(i) == true,
          excluded: row['exclusions']?.contains(i) == true,
          legacy: legacy,
          stellar: stellar,
        );
        if (decision == IndexDecision.used) used.add(i);
        if (decision.retryLegacy || decision.retryStellar) {
          retry[i] = [
            if (decision.retryLegacy) ...failed,
            if (decision.retryStellar) 'stellar',
          ];
        }
        gap = StellarCatchUpScan.advance(gap, decision);
      }
      expect(used, expected['restoredIndexes']);
      expect(i - 1, expected['lastIndexChecked']);
      expect(retry, {
        for (final item in expected['pendingRechecks'])
          item['index']: item['recheck'],
      });
    });
  }
}
