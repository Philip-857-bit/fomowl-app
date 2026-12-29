import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/account.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_activation.dart';
import 'reserve_samples.dart';

void main() {
  // Feature: stellar-native-integration, Property 10
  test('activation depends on observed existence, never balance', () {
    final random = Random(10);
    expect(activationState(null), ActivationState.addressAvailable);
    for (var i = 0; i < 256; i++) {
      final account = active(i.isEven ? 0 : random.nextInt(1 << 30));
      expect(activationState(account), ActivationState.active);
      expect(
        activationState(AccountAbsent(network, 'G', observed(i))),
        ActivationState.unactivated,
      );
      expect(
        activationState(const AccountUnavailable(network, 'G')),
        ActivationState.activationUnknown,
      );
      expect(
        activationState(
          AccountAbsent(network, 'G', (sequence: -i, closeTime: now)),
        ),
        ActivationState.activationUnknown,
      );
    }
  });
  test('activation minimum needs a fresh reserve on the selected network', () {
    expect(
      minimumStartingBalance(network, params(5000000, age: 60), now: now),
      BigInt.from(10000000),
    );
    for (final p in [
      null,
      params(0),
      params(1, age: 61),
      params(1, age: -1),
      params(1, net: StellarNetwork.pubnet),
    ]) {
      expect(minimumStartingBalance(network, p, now: now), isNull);
    }
    expect(
      () => minimumStartingBalance(network, params(1 << 62), now: now),
      throwsFormatException,
    );
  });
}
