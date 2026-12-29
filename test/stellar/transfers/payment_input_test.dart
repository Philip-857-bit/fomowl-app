import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/services/stellar/crypto/stellar_native_crypto.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_payment_input.dart';
import 'package:fomowl_wallet/src/rust/frb_generated.dart';

void main() {
  setUpAll(() async => RustLib.init());
  test('exact seven-digit amounts and signed 64-bit boundary', () {
    expect(paymentUnits('0.0000001'), BigInt.one);
    expect(paymentUnits('922337203685.4775807'), StellarNumbers.maxI64);
    for (final input in [
      '922337203685.4775808',
      '0',
      '-1',
      '1e5',
      '0.00000001',
      ' 1',
      '1.',
      '1,00',
    ]) {
      expect(() => paymentUnits(input), throwsFormatException, reason: input);
    }
  });
  test('memo value and type are explicit and enforce UTF-8 limits', () {
    expect(paymentInputMemo(StellarMemoType.text, ' 00042 ').value, ' 00042 ');
    expect(paymentInputMemo(StellarMemoType.text, '🦉' * 7).value, '🦉' * 7);
    expect(
      () => paymentInputMemo(StellarMemoType.text, '🦉' * 8),
      throwsFormatException,
    );
    expect(
      () => paymentInputMemo(StellarMemoType.hash, 'A' * 63),
      throwsFormatException,
    );
    expect(
      paymentInputMemo(StellarMemoType.returnHash, 'A' * 64).value,
      'A' * 64,
    );
    expect(
      paymentInputMemo(StellarMemoType.id, '18446744073709551615').value,
      '18446744073709551615',
    );
  });
  test('muxed recipients preserve routing and refuse any memo', () async {
    const crypto = StellarNativeCrypto();
    final base = await crypto.derive(Uint8List(64), 1);
    final mux = await crypto.mux(base, '42');
    final payment = await paymentInput(
      network: StellarNetwork.testnet,
      address: mux,
      usdc: false,
      amount: '1',
      kind: StellarMemoType.none,
      memo: '',
    );
    expect(payment.destination!.baseAccount, base);
    expect(payment.destination!.muxedId, '42');
    await expectLater(
      paymentInput(
        network: StellarNetwork.testnet,
        address: mux,
        usdc: false,
        amount: '1',
        kind: StellarMemoType.text,
        memo: 'route',
      ),
      throwsFormatException,
    );
  });
}
