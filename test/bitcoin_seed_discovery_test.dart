@Tags(['ffi'])
library;

import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fomowl_wallet/models/bitcoin_account_state.dart';
import 'package:fomowl_wallet/models/bitcoin_network_data.dart';
import 'package:fomowl_wallet/services/bitcoin/bitcoin_native_crypto.dart';
import 'package:fomowl_wallet/services/bitcoin/bitcoin_network_service.dart';
import 'package:fomowl_wallet/services/bitcoin/bitcoin_seed_account_discovery.dart';
import 'package:fomowl_wallet/services/storage_service.dart';
import 'package:fomowl_wallet/services/wallet_service.dart';
import 'package:fomowl_wallet/services/wallet_vault_service.dart';
import 'package:fomowl_wallet/src/rust/frb_generated.dart';
import 'helpers/bitcoin_memory_store.dart';

const mnemonic =
    'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';

class PublicDiscoveryNetwork extends Fake implements BitcoinNetworkApi {
  final String usedAddress;
  PublicDiscoveryNetwork(this.usedAddress);
  @override
  Future<List<BitcoinAddressActivity>> fetchAccountState(
    String identity,
    BitcoinProductNetwork network,
    List<String> addresses,
  ) async {
    expect(identity, '0xauthentication');
    expect(addresses, hasLength(40));
    expect(addresses.every((value) => value.startsWith('bc1')), isTrue);
    expect(addresses.any((value) => value.contains('xpub')), isFalse);
    return addresses
        .map(
          (address) => BitcoinAddressActivity.fromJson({
            'address': address,
            'used': address == usedAddress,
            'confirmedBalanceSats': 0,
            'mempoolBalanceSats': 0,
            'txCount': address == usedAddress ? 1 : 0,
            'utxos': [],
          }),
        )
        .toList();
  }
}

class IndexDiscovery extends Fake implements BitcoinSeedDiscoveryApi {
  final calls = <int>[];
  final identities = <String>[];
  bool outage = false;
  Future<void> Function()? onIndexThree;
  @override
  Future<bool> hasActivity(Uint8List seed, String identity, int index) async {
    expect(seed, hasLength(64));
    calls.add(index);
    identities.add(identity);
    if (outage) throw const BitcoinNetworkException(500);
    if (index == 3) await onIndexThree?.call();
    return index == 3;
  }
}

class InterruptedMigration extends WalletService {
  InterruptedMigration(StorageService storage)
    : super(
        storageService: storage,
        bitcoinDiscoveryEnabled: () => false,
        seedAccountActivityChecker:
            ({
              required evmAddress,
              required solanaAddress,
              required tronAddress,
              required derivationIndex,
            }) async => derivationIndex == 1,
      );

  int attempts = 0;
  @override
  Future<void> migrateWalletVaults() async {
    if (++attempts == 2) throw StateError('Interrupted after save');
    await super.migrateWalletVaults();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => RustLib.init());
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    WalletVaultService.unlock();
  });
  tearDown(WalletVaultService.lockAll);

  test(
    'parallel checkpoint updates preserve other groups and respect reset',
    () async {
      final storage = StorageService(secureStore: MemoryStore());
      await Future.wait([
        storage.setPendingSeedDiscovery('a', {'from': 1}),
        storage.setPendingSeedDiscovery('b', {'from': 2}),
      ]);
      expect(
        (await storage.getPendingSeedDiscoveries()).keys,
        unorderedEquals(['a', 'b']),
      );
      await Future.wait([
        storage.setPendingSeedDiscovery('a', null),
        storage.setPendingSeedDiscovery('b', {'from': 3}),
      ]);
      expect(await storage.getPendingSeedDiscoveries(), {
        'b': {'from': 3},
      });
      await Future.wait([
        storage.setPendingSeedDiscovery('b', {'from': 4}),
        storage.clearAll(),
      ]);
      expect(await storage.getPendingSeedDiscoveries(), isEmpty);
    },
  );

  test(
    'retries provisioning a persisted account before completing recovery',
    () async {
      final storage = StorageService(secureStore: MemoryStore());
      final service = InterruptedMigration(storage);
      await service.importWalletsFromMnemonic(mnemonic);
      await service.resumeSeedAccountDiscovery();
      expect(service.attempts, 3);
      expect(
        (await storage.getWalletAccounts()).map((a) => a.derivationIndex),
        [0, 1],
      );
      expect(await storage.getPendingSeedDiscoveries(), isEmpty);
    },
  );
  test(
    'native BIP86-only past activity is discoverable even when its balance is zero',
    () async {
      const crypto = NativeBitcoinCrypto();
      final seed = await crypto.mnemonicToSeed(mnemonic);
      try {
        final account = await crypto.deriveAccount(
          seed,
          BitcoinProductNetwork.mainnet,
          3,
          BitcoinPurpose.bip86,
        );
        final used = await crypto.deriveAddress(
          account,
          BitcoinKeychain.receive,
          0,
        );
        final discovery = BitcoinSeedAccountDiscovery(
          network: PublicDiscoveryNetwork(used),
        );
        expect(
          await discovery.hasActivity(seed, '0xauthentication', 3),
          isTrue,
        );
        expect(
          await discovery.hasActivity(seed, '0xauthentication', 2),
          isFalse,
        );
        await expectLater(
          discovery.hasActivity(seed, '0xauthentication', 20),
          throwsArgumentError,
        );
      } finally {
        seed.fillRange(0, seed.length, 0);
      }
    },
  );
  test(
    'seed import restores higher Bitcoin-only account using the saved root wallet identity',
    () async {
      final storage = StorageService(
        secureStore: MemoryStore(),
        sharedPreferences: await SharedPreferences.getInstance(),
      );
      final discovery = IndexDiscovery();
      final service = WalletService(
        storageService: storage,
        bitcoinSeedDiscovery: discovery,
        bitcoinDiscoveryEnabled: () => true,
        seedAccountActivityChecker:
            ({
              required evmAddress,
              required solanaAddress,
              required tronAddress,
              required derivationIndex,
            }) async => false,
      );
      final imported = await service.importWalletsFromMnemonic(mnemonic);
      expect(imported, hasLength(1));
      await service.resumeSeedAccountDiscovery();
      final wallets = await storage.getWalletAccounts();
      expect(await storage.getWalletAddress(), imported.first['address']);
      expect(await storage.getCurrentDerivationIndex(), 0);
      expect(await storage.getPendingSeedDiscoveries(), isEmpty);
      expect(wallets.map((wallet) => wallet.derivationIndex), [0, 3]);
      expect(discovery.calls, [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(discovery.identities.toSet(), {imported.first['address']!});
      for (final index in [1, 2, 4]) {
        await service.createAdditionalWallet();
        expect(await storage.getCurrentDerivationIndex(), index);
      }
    },
  );
  test(
    'provider outage keeps the search pending and a retry finishes it',
    () async {
      final storage = StorageService(
        secureStore: MemoryStore(),
        sharedPreferences: await SharedPreferences.getInstance(),
      );
      final discovery = IndexDiscovery()..outage = true;
      final service = WalletService(
        storageService: storage,
        bitcoinSeedDiscovery: discovery,
        bitcoinDiscoveryEnabled: () => true,
        seedAccountActivityChecker:
            ({
              required evmAddress,
              required solanaAddress,
              required tronAddress,
              required derivationIndex,
            }) async => false,
      );
      final imported = await service.importWalletsFromMnemonic(mnemonic);
      expect(imported, hasLength(1));
      await service.resumeSeedAccountDiscovery();
      expect(imported, hasLength(1));
      expect((await storage.getWalletAccounts()).single.derivationIndex, 0);
      expect(
        (await storage.getPendingSeedDiscoveries()).values.single['from'],
        1,
      );

      expect(WalletService.discoveryStatus.value, SeedDiscoveryStatus.paused);
      discovery.outage = false;
      await service.resumeSeedAccountDiscovery();
      expect(WalletService.discoveryStatus.value, SeedDiscoveryStatus.idle);
      expect(
        (await storage.getWalletAccounts()).map((w) => w.derivationIndex),
        [0, 3],
      );
      expect(await storage.getPendingSeedDiscoveries(), isEmpty);
    },
  );

  Future<(StorageService, WalletService, IndexDiscovery)> setUpImport() async {
    final storage = StorageService(
      secureStore: MemoryStore(),
      sharedPreferences: await SharedPreferences.getInstance(),
    );
    final discovery = IndexDiscovery();
    final service = WalletService(
      storageService: storage,
      bitcoinSeedDiscovery: discovery,
      bitcoinDiscoveryEnabled: () => true,
      seedAccountActivityChecker:
          ({
            required evmAddress,
            required solanaAddress,
            required tronAddress,
            required derivationIndex,
          }) async => false,
    );
    return (storage, service, discovery);
  }

  test('a wallet removed during a check is not recreated', () async {
    final (storage, service, discovery) = await setUpImport();
    discovery.onIndexThree = storage.clearAll;
    await service.importWalletsFromMnemonic(mnemonic);
    await service.resumeSeedAccountDiscovery();
    expect(await storage.getWalletAccounts(), isEmpty);
    expect(await storage.getPendingSeedDiscoveries(), isEmpty);
  });

  test('locking pauses the search and unlocking finishes it', () async {
    final (storage, service, discovery) = await setUpImport();
    discovery.onIndexThree = WalletVaultService.lockAll;
    await service.importWalletsFromMnemonic(mnemonic);
    await service.resumeSeedAccountDiscovery();
    expect(await storage.getWalletAccounts(), hasLength(1));
    expect(discovery.calls.last, 3);
    expect(
      (await storage.getPendingSeedDiscoveries()).values.single['from'],
      3,
    );

    discovery.onIndexThree = null;
    WalletVaultService.unlock();
    await service.resumeSeedAccountDiscovery();
    expect((await storage.getWalletAccounts()).map((w) => w.derivationIndex), [
      0,
      3,
    ]);
    expect(await storage.getPendingSeedDiscoveries(), isEmpty);
  });
}
