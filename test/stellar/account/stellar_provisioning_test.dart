import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/wallet_account.dart';
import 'package:fomowl_wallet/services/native_crypto.dart';
import 'package:fomowl_wallet/services/storage_service.dart';
import 'package:fomowl_wallet/services/wallet_vault_service.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_provisioning_service.dart';
import 'package:fomowl_wallet/src/rust/frb_generated.dart';
import '../../helpers/bitcoin_memory_store.dart';

const phrase =
    'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';

class _Storage extends StorageService {
  _Storage(MemoryStore memory, SharedPreferences prefs)
    : super(secureStore: memory, sharedPreferences: prefs);
  int reads = 0;
  Completer<String?>? pending;
  @override
  Future<String?> getMnemonicForSeedWallet(String address) async {
    reads++;
    return pending == null ? phrase : await pending!.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Storage storage;
  late MemoryStore memory;
  late WalletAccount wallet;
  const network = StellarNetwork.testnet;
  setUpAll(() async {
    await RustLib.init();
    final seed = await NativeCrypto.mnemonicToSeed(phrase);
    wallet = WalletAccount(
      address: await NativeCrypto.deriveEvmAddressFromSeed(seed, 2),
      name: 'test',
      origin: WalletOrigin.derived,
      derivationIndex: 2,
      createdAt: DateTime.utc(2026),
    );
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    memory = MemoryStore();
    storage = _Storage(memory, await SharedPreferences.getInstance());
    WalletVaultService.unlock();
  });
  Future<ProvisionResult> ensure([WalletAccount? w]) =>
      StellarProvisioningService(
        storage,
      ).ensureWallet(w ?? wallet, network, admitted: () => true);
  test(
    'concurrent opens, downgrade and re-upgrade preserve ciphertext and legacy keys',
    () async {
      memory.values['legacy'] = 'keep';
      final first = ensure();
      expect(identical(first, ensure()), isTrue);
      expect(await first, ProvisionResult.ready);
      expect(storage.reads, 1);
      final saved = Map.of(memory.values);
      expect(saved['legacy'], 'keep');
      expect(memory.writes.every((k) => k.startsWith('stellar_')), isTrue);
      expect(
        await storage.stellarAccounts.publicStore.read(wallet.address, network),
        isNotNull,
      );
      WalletVaultService.unlock();
      expect(await ensure(), ProvisionResult.ready);
      expect(memory.values, saved);
      final slot = memory.values.keys.singleWhere(
        (k) => k.startsWith('stellar_vault_'),
      );
      memory.values[slot] = 'corrupt';
      expect(await ensure(), ProvisionResult.retry);
      expect(memory.values[slot], 'corrupt');
    },
  );
  test('lock cancels seed read even after immediate unlock', () async {
    storage.pending = Completer();
    final pending = ensure();
    await WalletVaultService.lockAll();
    WalletVaultService.unlock();
    storage.pending!.complete(phrase);
    expect(await pending, ProvisionResult.retry);
    expect(memory.writes, isEmpty);
    expect(await ensure(), ProvisionResult.ready);
  });
  test('wrong identity cannot seal or affect a healthy wallet', () async {
    final other = WalletAccount(
      address: '0x0000000000000000000000000000000000000000',
      name: 'wrong',
      origin: WalletOrigin.derived,
      createdAt: DateTime.utc(2026),
    );
    expect(await ensure(other), ProvisionResult.retry);
    expect(memory.writes, isEmpty);
    expect(await ensure(), ProvisionResult.ready);
  });
}
