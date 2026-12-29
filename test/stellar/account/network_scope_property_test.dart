import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_public_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Feature: stellar-native-integration, Property 5
  test('256 interleaved admissions preserve per-network timestamps', () async {
    SharedPreferences.setMockInitialValues({});
    final queue = StellarStorageQueue();
    final store = StellarPublicStore(SharedPreferences.getInstance, queue);
    final gen = queue.capture('0xabc');
    final rng = Random(5);
    final times = <StellarNetwork, DateTime>{};
    for (var i = 0; i < 256; i++) {
      final network = StellarNetwork.values[rng.nextInt(2)];
      final time = DateTime.utc(2026).add(Duration(seconds: i));
      times[network] = time;
      await store.admit(
        '0xabc',
        generation: gen,
        index: 0,
        gAddress: 'GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6',
        admission: (
          network: network,
          admittedAt: time,
          policyStage: 'internal',
        ),
      );
      for (final n in StellarNetwork.values) {
        expect((await store.read('0xabc', n))?.admission.admittedAt, times[n]);
      }
    }
  });
}
