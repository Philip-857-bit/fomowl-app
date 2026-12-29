import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/account.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/services/stellar/assets/stellar_pinned_assets.dart';
import 'package:fomowl_wallet/services/stellar/assets/stellar_asset_verification.dart';
import 'package:fomowl_wallet/services/stellar/assets/stellar_trustline_policy.dart';
import '../account/reserve_samples.dart';
import 'asset_verification_property_test.dart' show fixture;

final asset = pinnedUsdc(network);
final policy = StellarTrustlinePolicy(
  StellarAssetVerification(network, [asset], report: (_) {}),
);
ActiveStellarAccount holding(
  TrustlineAuthorization auth,
  int amount,
  int buying,
  int selling,
) {
  final a = active(20000000);
  return ActiveStellarAccount(
    network,
    'G',
    observedLedger: a.observedLedger,
    sequence: a.sequence,
    subentryCount: 1,
    numSponsoring: 0,
    numSponsored: 0,
    signers: a.signers,
    thresholds: a.thresholds,
    balances: [
      ...a.balances,
      (
        asset: asset,
        balance: BigInt.from(amount),
        buyingLiabilities: BigInt.from(buying),
        sellingLiabilities: BigInt.from(selling),
        trustline: (
          authorization: auth,
          limit: BigInt.from(100),
          authRequired: true,
          authRevocable: true,
          clawbackEnabled: false,
        ),
      ),
    ],
  );
}

void main() {
  // Property 14
  test(
    'active XLM and issued-asset receipt are independent of spendable XLM',
    () {
      for (var i = 0; i < 256; i++) {
        final auth = TrustlineAuthorization.values[i % 3];
        final a = holding(auth, i % 100, i % 13, 0);
        final available = 100 - i % 100 - i % 13;
        expect(
          policy.canReceive(a, asset),
          auth == TrustlineAuthorization.authorized && available > 0,
        );
        expect(
          policy.canReceive(a, asset, amount: BigInt.from(20)),
          auth == TrustlineAuthorization.authorized && available >= 20,
        );
        expect(policy.canReceive(a, StellarAsset.native), isTrue);
      }
      expect(policy.canReceive(active(0), StellarAsset.native), isTrue);
      expect(policy.canReceive(active(0), asset), isFalse);
      expect(
        policy.canReceive(
          AccountAbsent(network, 'G', observed()),
          StellarAsset.native,
        ),
        isFalse,
      );
    },
  );
  for (final row in fixture['trustlines']) {
    test(row['id'], () {
      final line = row['trustline'];
      if (line == null) {
        expect(
          policy
              .change(
                account: active(15000100),
                asset: asset,
                add: true,
                ledger: params(5000000),
                maximumFee: BigInt.from(100),
                now: now,
              )
              .limit
              .toString(),
          row['expected']['limitStroops'],
        );
        return;
      }
      final auth = switch (line['authorization']) {
        'authorized' => TrustlineAuthorization.authorized,
        'unauthorized' => TrustlineAuthorization.unauthorized,
        'authorized_to_maintain_liabilities' =>
          TrustlineAuthorization.maintainLiabilities,
        _ => null,
      };
      final result = destinationLineBlock(
        LineStatus.values.byName(line['status']),
        auth,
        BigInt.tryParse(line['receiveCapacityStroops'] ?? ''),
        BigInt.parse(row['amountStroops'] ?? '1'),
      );
      expect(result, switch (row['expected']['reason']) {
        'destination_trustline_unauthorized' => TrustlineBlock.unauthorized,
        'destination_trustline_absent' => TrustlineBlock.absent,
        'destination_trustline_full' => TrustlineBlock.full,
        'destination_preflight_unavailable' => TrustlineBlock.unavailable,
        _ => fail('unknown fixture'),
      });
    });
  }
  test(
    'one stroop short and outstanding balances or liabilities block changes',
    () {
      TrustlineDecision change(ActiveStellarAccount a, {bool add = false}) =>
          policy.change(
            account: a,
            asset: asset,
            add: add,
            ledger: params(5000000),
            maximumFee: BigInt.from(100),
            now: now,
          );
      expect(change(active(15000099), add: true).shortfall, BigInt.one);
      const auth = TrustlineAuthorization.authorized;
      expect(change(holding(auth, 0, 0, 0)).limit, BigInt.zero);
      expect(change(holding(auth, 1, 0, 0)).block, TrustlineBlock.balance);
      expect(change(holding(auth, 0, 1, 0)).block, TrustlineBlock.liabilities);
      expect(change(holding(auth, 0, 0, 1)).block, TrustlineBlock.liabilities);
    },
  );
}
