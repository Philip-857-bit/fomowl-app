import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/journal.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/services/stellar/submission/duplicate_intent_policy.dart';
import 'journal_samples.dart';

void main() {
  // Property 26
  test(
    'duplicate warning is scoped by network, source, exact destination, issuer and amount',
    () {
      for (var mask = 0; mask < 256; mask++) {
        final asset = IssuedAsset('USDC', 'issuer');
        final prior = summary(asset: asset);
        final state = JournalState.values[mask % JournalState.values.length];
        final next = (
          intentId: 'new',
          network: mask & 1 == 0 ? network : StellarNetwork.pubnet,
          source: mask & 2 == 0 ? source : 'other',
          sequence: sequence + BigInt.one,
          feePerOperation: BigInt.one,
          confirmedMaxFee: BigInt.one,
          maxTime: maxTime,
          summary: summary(
            destination: mask & 4 == 0 ? target : 'other',
            amount: mask & 8 == 0 ? 1 : 2,
            asset: mask & 16 == 0 ? asset : IssuedAsset('USDC', 'different'),
          ),
        );
        final warning = [
          JournalState.unresolved,
          JournalState.needsReview,
          JournalState.rejected,
        ].contains(state);
        expect(
          duplicateIntentWarning(next, [entry(state: state, details: prior)]),
          mask & 31 == 0 && warning,
        );
      }
    },
  );
}
