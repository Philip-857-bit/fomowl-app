import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/services/stellar/assets/stellar_trustline_policy.dart';
import 'package:fomowl_wallet/screens/wallet/stellar/usdc_setup/usdc_setup_view_model.dart';
import '../account/reserve_samples.dart';
import '../transfers/send_gate_property_test.dart' show wallet, assets, usdc;
import 'stellar_receive_test.dart' show address, target;

void main() {
  test(
    'setup uses live reserve and accounts for a one-stroop fee shortfall',
    () {
      SetupPreview? preview(int amount, {int age = 0}) => setupPreview(target, (
        account: wallet(address, amount),
        assets: assets,
        ledger: params(100, age: age),
        stats: null,
      ), now);
      expect(preview(300)!.issuer, usdc.issuer);
      expect(preview(300)!.fee, BigInt.one);
      expect(preview(300)!.reserve, BigInt.from(100));
      expect(preview(300)!.shortfall, BigInt.one);
      expect(preview(301)!.shortfall, isNull);
      expect(preview(301, age: 61), isNull);
    },
  );
  test('pending and full lines never suggest creating the same line again', () {
    for (final item in [
      (false, 10, SetupState.pending),
      (true, 200, SetupState.full),
      (true, 10, SetupState.ready),
    ]) {
      final model = setupPreview(target, (
        account: wallet(
          address,
          1000,
          line: true,
          balance: item.$2,
          authorized: item.$1,
        ),
        assets: assets,
        ledger: params(100),
        stats: null,
      ), now);
      expect(model!.state, item.$3);
      expect(model.fee, isNull);
    }
  });
  test('removal preview enforces zero balance, reserve, and fee', () {
    RemovalPreview? preview({
      int xlm = 1000,
      int balance = 0,
      bool line = true,
      int age = 0,
    }) => removalPreview(target, (
      account: wallet(address, xlm, line: line, balance: balance),
      assets: assets,
      ledger: params(100, age: age),
      stats: null,
    ), now);

    expect(preview(line: false), isNull);
    expect(preview(age: 61), isNull);

    final ok = preview(xlm: 400, balance: 0)!;
    expect(ok.block, isNull);
    expect(ok.reclaimedReserve, BigInt.from(100));
    expect(ok.fee, BigInt.one);
    expect(ok.shortfall, isNull);

    final nonZero = preview(xlm: 400, balance: 1)!;
    expect(nonZero.block, TrustlineBlock.balance);

    final short = preview(xlm: 300, balance: 0)!;
    expect(short.block, TrustlineBlock.insufficientXlm);
    expect(short.shortfall, BigInt.one);
  });
}
