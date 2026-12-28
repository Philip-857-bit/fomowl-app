import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/account.dart';
import 'package:fomowl_wallet/models/stellar/transaction.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/services/stellar/assets/stellar_pinned_assets.dart';
import 'package:fomowl_wallet/services/stellar/assets/stellar_asset_verification.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_operation_selector.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_fee_policy.dart';
import '../account/reserve_samples.dart';
import '../assets/asset_verification_property_test.dart' show fixture;

void main() {
  final usdc = pinnedUsdc(network);
  final assets = StellarAssetVerification(network, [usdc], report: (_) {});
  // Property 15
  test(
    '256 combinations of destination evidence, freshness, amount, asset and address',
    () {
      for (var i = 0; i < 256; i++) {
        bool flag(int bit) => i & (1 << bit) != 0;
        final age = flag(0) ? 31 : 30;
        final evidence = flag(1)
            ? active(0, age: age)
            : AccountAbsent(network, 'G', observed(age));
        final result = selectOperation(
          assets: assets,
          source: flag(6) ? 'G' : 'other',
          destination: flag(2)
              ? StellarDestination.muxed('M', 'G', '0')
              : const StellarDestination.account('G'),
          evidence: flag(7) ? const AccountUnavailable(network, 'G') : evidence,
          asset: flag(3) ? usdc : StellarAsset.native,
          amount: BigInt.from(flag(4) ? 9 : 10),
          ledger: flag(5) ? null : params(5),
          now: now,
        );
        final blocked = flag(0) || flag(6) || flag(7);
        final create = !flag(1) && !flag(2) && !flag(3) && !flag(4) && !flag(5);
        expect(
          result.operation,
          blocked
              ? null
              : flag(1)
              ? StellarOperation.payment
              : create
              ? StellarOperation.createAccount
              : null,
          reason: 'mask $i',
        );
        expect(result.block == null, result.operation != null);
      }
    },
  );
  for (final row in fixture['issuerDestinations']) {
    test(row['id'], () {
      final base =
          (row['destinationBaseAccount'] ?? row['destination']) as String;
      final address = row['destination'] as String;
      final result = selectOperation(
        assets: assets,
        source: 'other',
        destination: address == base
            ? StellarDestination.account(base)
            : StellarDestination.muxed(address, base, '0'),
        evidence: AccountUnavailable(network, base),
        asset: usdc,
        amount: BigInt.one,
        ledger: null,
        now: now,
      );
      expect(result.block, OperationBlock.issuerPayment);
    });
  }
  test(
    'fees need a fresh floor and cap confirmation is strictly above 10000',
    () {
      StellarFeeStats stats(int value, {int age = 0}) => (
        network: network,
        observedLedger: observed(age),
        baseFee: BigInt.from(250),
        recommended: BigInt.from(value),
        stale: age > 30,
      );
      StellarFeeQuote? quote(int value, {int age = 0}) => quoteFee(
        network,
        now,
        ledger: null,
        stats: stats(value, age: age),
        operations: 2,
      );
      expect(quote(100)!.maximumFee, BigInt.from(500));
      expect(quote(10000)!.confirmHighFee, isFalse);
      expect(quote(10001)!.confirmHighFee, isTrue);
      expect(quote(300, age: 60)!.warnDelay, isTrue);
      expect(quote(300, age: 61), isNull);
      expect(
        quoteFee(network, now, ledger: params(5), stats: null)!.warnDelay,
        isTrue,
      );
      expect(
        quoteFee(
          network,
          now,
          ledger: params(5),
          stats: stats(300, age: 61),
        )!.perOperation,
        BigInt.from(300),
      );
      expect(() => quote(1 << 31), throwsFormatException);
    },
  );
}
