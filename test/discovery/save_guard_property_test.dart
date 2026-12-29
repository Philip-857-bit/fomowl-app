import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/wallet_account.dart';
import 'package:fomowl_wallet/services/discovery/discovery_save_guard.dart';
import 'package:fomowl_wallet/services/storage_service.dart';
import 'package:fomowl_wallet/services/wallet_vault_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../helpers/bitcoin_memory_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Feature: stellar-native-integration, Property 39
  test('save requires all five live conditions and positive evidence', () {
    for (var i = 0; i < 64; i++) {
      bool flag(int n) => i & (1 << n) != 0;
      final outcome = DiscoverySaveGuard.decide(
        active: flag(0),
        current: flag(1),
        groupExists: flag(2),
        excluded: flag(3),
        saved: flag(4),
        used: flag(5),
      );
      expect(outcome == DiscoveryDecision.save, i == 39, reason: 'mask $i');
      expect(
        outcome == DiscoveryDecision.resume,
        i == 23 || i == 55,
        reason: 'mask $i',
      );
    }
  });

  test(
    'rechecks run, removal, identity, exclusions and lock generation at commit',
    () async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService(secureStore: MemoryStore());
      WalletVaultService.unlock();
      addTearDown(WalletVaultService.lockAll);
      var current = true;
      final guard = DiscoverySaveGuard(storage, 'group', () async => current);
      var saves = 0;
      var resumes = 0;
      Future<DiscoveryDecision> attempt([
        int index = 1,
        String address = '0xb',
      ]) => guard.saveIfStillPermitted(
        index: index,
        address: address,
        used: true,
        save: () async {
          saves++;
        },
        resume: () async {
          resumes++;
        },
      );
      expect(await attempt(), DiscoveryDecision.stop);
      await storage.saveWallet(
        address: '0xa',
        privateKey: 'fixture',
        walletName: 'A',
        origin: WalletOrigin.derived,
        seedGroupId: 'group',
        derivationIndex: 0,
      );
      expect(await attempt(0, '0xa'), DiscoveryDecision.resume);
      expect(await attempt(0, '0xb'), DiscoveryDecision.stop);
      expect(await attempt(1, '0xa'), DiscoveryDecision.alreadyPresent);
      expect(await attempt(), DiscoveryDecision.save);
      current = false;
      expect(await attempt(), DiscoveryDecision.stop);
      current = true;
      final exclusion = StorageService.withWalletLock(
        () => storage.discoveryExclusions.add('group', 1),
      );
      final lateReply = attempt();
      await exclusion;
      expect(await lateReply, DiscoveryDecision.excluded);
      await WalletVaultService.lockAll();
      WalletVaultService.unlock();
      expect(await attempt(2), DiscoveryDecision.stop);
      expect(saves, 1);
      expect(resumes, 1);
    },
  );

  test('invalid exclusions block discovery and reset clears them', () async {
    SharedPreferences.setMockInitialValues({
      'discovery_exclusions_group': <String>['-1'],
    });
    final storage = StorageService(secureStore: MemoryStore());
    await expectLater(
      storage.discoveryExclusions.read('group'),
      throwsFormatException,
    );
    await storage.clearAll();
    expect(await storage.discoveryExclusions.read('group'), isEmpty);
  });
}
