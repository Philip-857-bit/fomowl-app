import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/services/stellar/discovery/stellar_index_evidence.dart';
import 'package:fomowl_wallet/services/stellar/discovery/stellar_discovery_probe.dart';

void main() {
  test(
    'Property 31: exhaustive independent chain evidence, exclusions and saved slots',
    () {
      for (final saved in [false, true]) {
        for (final excluded in [false, true]) {
          for (final legacy in LegacyEvidence.values) {
            for (final s in <IndexActivity?>[
              null,
              for (final existence in Existence.values)
                for (final history in Activity.values)
                  (existence: existence, history: history),
            ]) {
              final result = evaluateIndex(
                saved: saved,
                excluded: excluded,
                legacy: legacy,
                stellar: s,
              );
              final positive =
                  legacy == LegacyEvidence.positive ||
                  s?.history == Activity.found ||
                  s?.existence == Existence.found;
              final eligible = !saved && !excluded && !positive;
              final missing =
                  s?.history == Activity.unavailable ||
                  s?.existence == Existence.unavailable;
              expect(result == IndexDecision.saved, saved);
              expect(result == IndexDecision.excluded, !saved && excluded);
              expect(
                result == IndexDecision.used,
                !saved && !excluded && positive,
              );
              expect(
                result.retryLegacy,
                eligible && legacy == LegacyEvidence.pending,
              );
              expect(result.retryStellar, eligible && missing);
              expect(
                result.unusedGap,
                eligible && legacy == LegacyEvidence.negative && !missing,
              );
              expect(
                result == IndexDecision.limited,
                result.unusedGap && s?.history == Activity.limited,
              );
            }
          }
        }
      }
    },
  );
  test('wrong identity or partial evidence cannot prove an unused slot', () {
    final row = {
      'accountId': 'G',
      'existence': 'not_found',
      'history': 'no_activity_in_coverage',
    };
    expect(StellarDiscoveryProbe.parse([row], 'G').history, Activity.limited);
    expect(StellarDiscoveryProbe.parse([row], 'H'), unavailableActivity);
    expect(StellarDiscoveryProbe.parse([row, row], 'G'), unavailableActivity);
    expect(
      StellarDiscoveryProbe.parse([
        {'accountId': 'G', 'existence': 'not_found'},
      ], 'G').history,
      Activity.unavailable,
    );
  });
}
