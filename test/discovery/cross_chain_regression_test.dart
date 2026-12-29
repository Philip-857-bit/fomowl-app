@Tags(['ffi'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/wallet_account.dart';
import 'package:fomowl_wallet/services/bitcoin/bitcoin_seed_account_discovery.dart';
import 'package:fomowl_wallet/services/storage_service.dart';
import 'package:fomowl_wallet/services/wallet_service.dart';
import 'package:fomowl_wallet/services/wallet_vault_service.dart';
import 'package:fomowl_wallet/src/rust/frb_generated.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../helpers/bitcoin_memory_store.dart';

const phrase =
    'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';

class _Bitcoin extends Fake implements BitcoinSeedDiscoveryApi {
  final Map evidence;
  _Bitcoin(this.evidence);
  @override
  Future<bool> hasActivity(Uint8List seed, String identity, int index) async =>
      evidence['$index']?['bitcoin'] == 'used';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => RustLib.init());
  late StorageService storage;
  late SharedPreferences prefs;
  late MemoryStore memory;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    WalletVaultService.unlock();
    prefs = await SharedPreferences.getInstance();
    memory = MemoryStore();
    storage = StorageService(secureStore: memory, sharedPreferences: prefs);
  });
  tearDown(WalletVaultService.lockAll);
  WalletService service(Future<bool> Function(int) probe, {Map? bitcoin}) =>
      WalletService(
        storageService: storage,
        bitcoinDiscoveryEnabled: () => bitcoin != null,
        bitcoinSeedDiscovery: _Bitcoin(bitcoin ?? {}),
        seedAccountActivityChecker:
            ({
              required evmAddress,
              required solanaAddress,
              required tronAddress,
              required derivationIndex,
            }) => probe(derivationIndex),
      );
  Future<List<int>> indexes() async => (await storage.getWalletAccounts())
      .where((a) => a.origin == WalletOrigin.derived)
      .map((a) => a.derivationIndex!)
      .toList();
  final cases =
      jsonDecode(
            File(
              'test/fixtures/stellar/acceptance/discovery/cross-chain-regression.json',
            ).readAsStringSync(),
          )['cases']
          as List;
  for (final row in cases) {
    test(row['id'] as String, () async {
      final evidence = row['evidence'] as Map;
      final calls = <int>[];
      final wallet = service((i) async {
        calls.add(i);
        return [
          'evm',
          'solana',
          'tron',
        ].any((family) => evidence['$i']?[family] == 'used');
      }, bitcoin: evidence);
      await wallet.createWalletFromMnemonic(phrase);
      final group = (await storage.getWalletAccounts()).single.seedGroupId!;
      for (final index in row['exclusions'] ?? []) {
        await storage.discoveryExclusions.add(group, index as int);
      }
      await wallet.importWalletsFromMnemonic(phrase);
      await wallet.resumeSeedAccountDiscovery();
      expect(await indexes(), row['expected']['restoredIndexes']);
      expect(calls.last, row['expected']['lastIndexChecked']);
      expect(await storage.getPendingSeedDiscoveries(), isEmpty);
      if (row['exclusions'] != null) expect(calls, isNot(contains(1)));
    });
  }

  test('pending at five breaks the gap and preserves a funded seven', () async {
    var outage = true;
    final calls = <int>[];
    final wallet = service((i) async {
      calls.add(i);
      if (i == 5 && outage) throw StateError('offline');
      return i == 7;
    });
    await wallet.importWalletsFromMnemonic(phrase);
    await wallet.resumeSeedAccountDiscovery();
    expect(calls.last, 12);
    expect(await indexes(), [0, 7]);
    expect(
      (await storage.getPendingSeedDiscoveries()).values.single['from'],
      5,
    );
    outage = false;
    await wallet.resumeSeedAccountDiscovery();
    expect(await storage.getPendingSeedDiscoveries(), isEmpty);
    expect(await indexes(), [0, 7]);
  });

  test(
    'completed scan, restart, re-import and manual restore preserve user intent',
    () async {
      final wallet = service((i) async => i == 1);
      await wallet.importWalletsFromMnemonic(phrase);
      await wallet.resumeSeedAccountDiscovery();
      final accounts = await storage.getWalletAccounts();
      final group = accounts.first.seedGroupId!;
      await storage.removeWalletAccount(accounts.last.address);
      storage = StorageService(secureStore: memory, sharedPreferences: prefs);
      final restarted = service((i) async => i == 1);
      await restarted.importWalletsFromMnemonic(phrase);
      await restarted.resumeSeedAccountDiscovery();
      expect(await indexes(), [0]);
      expect(await storage.discoveryExclusions.read(group), {1});
      await restarted.createAdditionalWallet(
        seedGroupId: group,
        restoreIndex: 1,
      );
      expect(await indexes(), [0, 1]);
      expect(await storage.discoveryExclusions.read(group), isEmpty);
      await storage.removeWalletAccount(accounts.first.address);
      await restarted.importWalletsFromMnemonic(phrase);
      await restarted.resumeSeedAccountDiscovery();
      expect(await indexes(), [1]);
      expect(await storage.discoveryExclusions.read(group), {0});
      await storage.saveWallet(
        address: '0xother',
        privateKey: 'fixture',
        walletName: 'other',
        origin: WalletOrigin.imported,
      );
      await storage.removeWalletAccount(accounts.last.address);
      expect(await storage.discoveryExclusions.read(group), isEmpty);
    },
  );

  test(
    'a removal completed during a network probe wins over a late positive',
    () async {
      late WalletService wallet;
      wallet = service((index) async {
        if (index != 1) return false;
        final extra = await wallet.createAdditionalWallet();
        await storage.removeWalletAccount(extra['address']!);
        return true;
      });
      await wallet.importWalletsFromMnemonic(phrase);
      await wallet.resumeSeedAccountDiscovery();
      expect(await indexes(), [0]);
      expect(await storage.getPendingSeedDiscoveries(), isEmpty);
    },
  );

  test(
    'superseded provider response cannot advance the replacement run',
    () async {
      final wallet = service((index) async {
        final group = (await storage.getWalletAccounts()).single.seedGroupId!;
        final pending = await storage.getPendingSeedDiscoveries();
        final run = pending[group]['run'] as int;
        await storage.setPendingSeedDiscovery(group, {
          'run': run + 1,
          'from': 1,
          'unused': 0,
          'added': <int>[],
        });
        return true;
      });
      await wallet.importWalletsFromMnemonic(phrase);
      await wallet.resumeSeedAccountDiscovery();
      expect(await indexes(), [0]);
      final pending = (await storage.getPendingSeedDiscoveries()).values.single;
      expect(pending['run'], isPositive);
      expect(pending['from'], 1);
    },
  );

  test(
    'a separately imported key cannot hide a later funded account',
    () async {
      final wallet = service((index) async => index == 1 || index == 6);
      final first = await wallet.createWalletFromMnemonic(
        phrase,
        derivationIndex: 1,
      );
      await storage.clearAll();
      await wallet.importWalletFromPrivateKey(first['privateKey']!);
      await wallet.importWalletsFromMnemonic(phrase);
      await wallet.resumeSeedAccountDiscovery();
      final accounts = await storage.getWalletAccounts();
      expect(
        accounts
            .singleWhere(
              (a) => a.address.toLowerCase() == first['address']!.toLowerCase(),
            )
            .origin,
        WalletOrigin.imported,
      );
      expect(await indexes(), [0, 6]);
      expect(await storage.getPendingSeedDiscoveries(), isEmpty);
    },
  );
}
