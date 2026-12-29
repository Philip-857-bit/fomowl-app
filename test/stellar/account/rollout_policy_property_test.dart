import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/wallet_account.dart';
import 'package:fomowl_wallet/services/runtime_config_service.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_admission_service.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_rollout_policy.dart';
import 'package:fomowl_wallet/services/storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../helpers/bitcoin_memory_store.dart';

const pub = StellarNetwork.pubnet;
const testnet = StellarNetwork.testnet;
const enabled = RuntimePolicySnapshot(
  stellarEnabled: true,
  stellarTestnetEnabled: true,
);
const stop = RuntimePolicySnapshot(
  stellarEnabled: true,
  stellarEmergencyShutdown: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Feature: stellar-native-integration, Property 36
  test('all rollout combinations and 256 freshness samples', () {
    final now = DateTime.utc(2026, 12, 28);
    final random = Random(36);
    for (var i = 0; i < 512; i++) {
      bool bit(int n) => i & (1 << n) != 0;
      final policy = RuntimePolicySnapshot(
        stellarEnabled: bit(0),
        stellarTestnetEnabled: bit(1),
        stellarEmergencyShutdown: bit(2),
      );
      final network = bit(3) ? testnet : pub;
      final policyAge = i < 256 ? 0 : random.nextInt(172800) - 1;
      final age = i < 256 ? 0 : random.nextInt(600) - 1;
      final allowed =
          bit(0) &&
          !bit(2) &&
          bit(4) &&
          (!bit(3) || (bit(1) && bit(5))) &&
          age >= 0 &&
          age <= 300 &&
          policyAge >= 0 &&
          policyAge <= 86400;
      expect(
        StellarRolloutPolicy.admits(
          policy,
          network,
          nonProduction: bit(5),
          now: now,
          checkedAt: now.subtract(Duration(seconds: policyAge)),
          capability: (
            network: network,
            available: bit(4),
            observedAt: now.subtract(Duration(seconds: age)),
          ),
        ),
        allowed,
        reason: 'case $i',
      );
    }
  });

  test('runtime flags default off and survive snapshot serialization', () {
    for (final snapshot in [enabled, stop, const RuntimePolicySnapshot()]) {
      expect(RuntimePolicySnapshot.fromJson(snapshot.toJson()), snapshot);
    }
    expect(enabled, isNot(stop));
    final invalid = RuntimePolicySnapshot.fromJson({
      'policy': {
        'features': {
          'stellarEnabled': 'true',
          'stellarTestnetEnabled': 1,
          'stellarEmergencyShutdown': 'false',
        },
      },
    });
    expect(invalid.stellarEnabled, isFalse);
    expect(invalid.stellarTestnetEnabled, isFalse);
    expect(invalid.stellarEmergencyShutdown, isTrue);
  });

  var policy = enabled;
  late RuntimeConfigService runtime;
  late StellarAdmissionService service;
  late DateTime now;
  late StorageService storage;
  StellarAdmissionService build(WalletOrigin origin) => StellarAdmissionService(
    runtime,
    WalletAccount(
      address: '0xabc',
      name: 'fixture',
      origin: origin,
      derivationIndex: 0,
      createdAt: now,
    ),
    storage.stellarAccounts.publicStore,
    clock: () => now,
  );
  Future<StellarCapability> available(StellarNetwork network) async =>
      (network: network, available: true, observedAt: now);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService(
      secureStore: MemoryStore(),
      sharedPreferences: await SharedPreferences.getInstance(),
    );
    policy = enabled;
    runtime = RuntimeConfigService.forTesting(
      client: MockClient(
        (_) async => http.Response(jsonEncode(policy.toJson()), 200),
      ),
    );
    now = DateTime.now();
    service = build(WalletOrigin.derived);
  });
  tearDown(() {
    service.dispose();
    runtime.dispose();
  });
  Future<void> refresh() async {
    await runtime.refresh();
    now = runtime.stellarPolicy!.checkedAt;
  }

  test(
    'testnet follows the build audience and imported wallets do not probe',
    () async {
      expect(service.mayProbe(pub), isFalse);
      await refresh();
      const audience = String.fromEnvironment('BITCOIN_BUILD_AUDIENCE');
      final internal = const {
        'internal',
        'test-users',
        'beta',
      }.contains(audience);
      expect(service.mayProbe(testnet), internal);
      expect(await service.checkAvailability(testnet, available), internal);
      expect(service.isAdmitted(pub), isFalse);
      final imported = build(WalletOrigin.imported);
      addTearDown(imported.dispose);
      expect(
        await imported.checkAvailability(pub, (_) => fail('unexpected probe')),
        isFalse,
      );
      expect(await service.offlineAccount(pub), isNull);
      expect(
        await service.checkAvailability(pub, (_) => available(testnet)),
        isFalse,
      );
      expect(await service.checkAvailability(pub, available), isTrue);
      now = now.add(const Duration(minutes: 5));
      expect(service.isAdmitted(pub), isTrue);
      now = now.add(const Duration(seconds: 1));
      expect(service.isAdmitted(pub), isFalse);
    },
  );

  test(
    'persisted Stellar policy has independent TTL and offline display',
    () async {
      final fixture =
          jsonDecode(
                File(
                  'test/fixtures/stellar/acceptance/compatibility/storage-and-policy.json',
                ).readAsStringSync(),
              )
              as Map;
      final state = (fixture['lifecycle'] as List).firstWhere(
        (e) => e['id'] == 'stale_policy_with_admission_record',
      )['state'];
      final prefs = await SharedPreferences.getInstance();
      final checked = now.subtract(const Duration(hours: 2));
      await prefs.setString(
        'owllet.runtime_policy.last_good.v1',
        jsonEncode({
          ...enabled.toJson(),
          'persistedAt': checked.toUtc().toIso8601String(),
        }),
      );
      await runtime.hydrate();
      expect(runtime.hasPolicy, isFalse);
      expect(service.mayProbe(pub), isTrue);
      final address = state['policyAdmissionRecord']['gAddress'] as String;
      await storage.stellarAccounts.publicStore.admit(
        '0xabc',
        generation: storage.stellarAccounts.capture('0xabc'),
        index: 0,
        gAddress: address,
        admission: (
          network: pub,
          admittedAt: checked,
          policyStage: 'production',
        ),
      );
      now = checked.add(Duration(seconds: state['policyAgeSeconds'] as int));
      expect(service.mayProbe(pub), isFalse);
      expect(service.canTransact(pub), isFalse);
      expect((await service.offlineAccount(pub))?.gAddress, address);
      for (final blocked in [const RuntimePolicySnapshot(), stop]) {
        policy = blocked;
        await refresh();
        expect(await service.offlineAccount(pub), isNull);
      }
      policy = enabled;
      await refresh();
      expect((await service.offlineAccount(pub))?.gAddress, address);
    },
  );

  test(
    'shutdown invalidates in-flight responses and requires reconciliation on resume',
    () async {
      await refresh();
      final pending = Completer<StellarCapability>();
      final probe = service.checkAvailability(pub, (_) => pending.future);
      final run = Completer<bool>();
      final reconcile = service.reconcile(pub, () => run.future);
      policy = stop;
      await refresh();
      expect(service.mayProbe(pub), isFalse);
      expect(
        await service.reconcile(pub, () => fail('unexpected reconciliation')),
        isFalse,
      );
      policy = enabled;
      await refresh();
      pending.complete(await available(pub));
      run.complete(true);
      expect(await probe, isFalse);
      expect(await reconcile, isFalse);
      expect(await service.checkAvailability(pub, available), isTrue);
      expect(service.canTransact(pub), isFalse);
      expect(await service.reconcile(pub, () async => true), isTrue);
      expect(service.canTransact(pub), isTrue);
      policy = const RuntimePolicySnapshot();
      await refresh();
      expect(service.isAdmitted(pub), isFalse);
      expect(service.canReconcile(pub), isTrue);
      expect(service.canTransact(pub), isFalse);
    },
  );
}
