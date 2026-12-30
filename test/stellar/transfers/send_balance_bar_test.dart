import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/account.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/screens/wallet/stellar/send/stellar_send_balance_bar.dart';
import '../account/reserve_samples.dart';
import '../transfers/send_gate_property_test.dart' show wallet, assets;
import '../screens/stellar_receive_test.dart' show address;

void main() {
  test('formatEditableStroops preserves exact BigInt decimals', () {
    expect(formatEditableStroops(BigInt.zero), '0');
    expect(formatEditableStroops(BigInt.one), '0.0000001');
    expect(formatEditableStroops(BigInt.from(12500000)), '1.25');
    expect(formatEditableStroops(BigInt.from(10000000)), '1');
    expect(
      formatEditableStroops(StellarNumbers.maxI64),
      '922337203685.4775807',
    );
  });

  test('maxSendableStroops subtracts reserve and fee for XLM', () {
    final evidence = (
      account: wallet(address, 500),
      assets: assets,
      ledger: params(100),
      stats: null,
    );
    // Reserve = 2 * 100 = 200; spendable = 300; fee = 1 -> max = 299.
    expect(
      maxSendableStroops(
        evidence: evidence,
        network: network,
        usdc: false,
        now: now,
      ),
      BigInt.from(299),
    );
    // Stale ledger returns null (never fake 0).
    final stale = (
      account: wallet(address, 500, age: 31),
      assets: assets,
      ledger: params(100),
      stats: null,
    );
    expect(
      maxSendableStroops(
        evidence: stale,
        network: network,
        usdc: false,
        now: now,
      ),
      isNull,
    );
    // Absent account returns null.
    final absent = (
      account: AccountAbsent(network, address, observed()),
      assets: assets,
      ledger: params(100),
      stats: null,
    );
    expect(
      maxSendableStroops(
        evidence: absent,
        network: network,
        usdc: false,
        now: now,
      ),
      isNull,
    );
  });

  test('maxSendableStroops returns authorized USDC spendable only', () {
    final authorized = (
      account: wallet(address, 500, line: true, balance: 150, authorized: true),
      assets: assets,
      ledger: params(100),
      stats: null,
    );
    expect(
      maxSendableStroops(
        evidence: authorized,
        network: network,
        usdc: true,
        now: now,
      ),
      BigInt.from(150),
    );
    final unauthorized = (
      account: wallet(
        address,
        500,
        line: true,
        balance: 150,
        authorized: false,
      ),
      assets: assets,
      ledger: params(100),
      stats: null,
    );
    expect(
      maxSendableStroops(
        evidence: unauthorized,
        network: network,
        usdc: true,
        now: now,
      ),
      isNull,
    );
  });
}
