import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/account.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_activation.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_reserves.dart';
import 'reserve_samples.dart';

void main() {
  // Feature: stellar-native-integration, Property 11
  test('256 exact reserve, sponsorship and selling liability combinations', () {
    final random = Random(11);
    for (var i = 0; i < 256; i++) {
      final sub = random.nextInt(50);
      final sponsor = random.nextInt(20);
      final sponsored = random.nextInt(sub + 3);
      final reserve = 1 + random.nextInt(10000000);
      final total = random.nextInt(1 << 30);
      final selling = random.nextInt(total + 1);
      final a = active(
        total,
        sub: sub,
        selling: selling,
        sponsoring: sponsor,
        sponsored: sponsored,
      );
      final result = StellarReserves.compute(a, params(reserve), now: now)!;
      final minimum =
          (sub + 2) * reserve + sponsor * reserve - sponsored * reserve;
      final free = max(0, total - selling - minimum);
      expect(result.minimum, BigInt.from(minimum));
      expect(result.spendable, BigInt.from(free));
      expect(result.externallySponsored, sponsored > 0);
      expect(
        result.state,
        free == 0 ? SpendabilityState.reserveOnly : SpendabilityState.spendable,
      );
    }
  });
  test(
    'stale, incomplete and invalid observations never become reserve-only',
    () {
      for (final a in [
        active(0, age: 31),
        active(0, age: -1),
        active(0, sponsored: 3),
        const AccountUnavailable(network, 'G'),
        AccountAbsent(network, 'G', observed()),
      ]) {
        expect(
          StellarReserves.compute(a, params(1), now: now).state,
          SpendabilityState.spendabilityUnknown,
        );
      }
      expect(
        StellarReserves.compute(
          active(0, age: 30),
          params(1, age: 60),
          now: now,
        ).state,
        SpendabilityState.reserveOnly,
      );
      expect(
        StellarReserves.compute(active(0), params(1, age: 61), now: now),
        isNull,
      );
      expect(
        () => StellarReserves.compute(active(0), params(1 << 62), now: now),
        throwsFormatException,
      );
    },
  );
  final fixture = jsonDecode(
    File(
      'test/fixtures/stellar/acceptance/reserves/balances.json',
    ).readAsStringSync(),
  );
  for (final row in fixture['cases']) {
    test(row['id'], () {
      final expected = row['expected'];
      final a = row['account'];
      if (row['trustline'] != null && a == null) {
        final line = row['trustline'];
        final asset = IssuedAsset('USDC', 'G');
        final capacity = receiveCapacity((
          asset: asset,
          balance: BigInt.parse(line['balanceStroops']),
          buyingLiabilities: BigInt.parse(line['buyingLiabilitiesStroops']),
          sellingLiabilities: BigInt.zero,
          trustline: (
            limit: BigInt.parse(line['limitStroops']),
            authorization: TrustlineAuthorization.authorized,
            authRequired: false,
            authRevocable: false,
            clawbackEnabled: false,
          ),
        ));
        expect(capacity.toString(), expected['receiveCapacityStroops']);
        return;
      }
      final ledger = params(int.parse(row['baseReserveStroops']));
      if (a == null) {
        expect(
          minimumStartingBalance(network, ledger, now: now).toString(),
          expected['minimumStartingBalanceStroops'],
        );
        return;
      }
      StellarReserves compute(int delta) => StellarReserves.compute(
        active(
          int.parse(a['balanceStroops']),
          selling: int.parse(a['sellingLiabilitiesStroops']),
          sub: a['numSubentries'] + delta,
          sponsoring: a['numSponsoring'],
          sponsored: a['numSponsored'],
        ),
        ledger,
        now: now,
      )!;
      final result = compute(0);
      expect(result.minimum.toString(), expected['minimumBalanceStroops']);
      expect(result.spendable.toString(), expected['spendableXlmStroops']);
      for (final delta in [-1, 1]) {
        final after =
            expected[delta == 1
                ? 'afterAddMinimumBalanceStroops'
                : 'afterRemoveMinimumBalanceStroops'];
        if (after != null) expect(compute(delta).minimum.toString(), after);
      }
    });
  }
}
