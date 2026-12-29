import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/wallet_account.dart';
import 'package:fomowl_wallet/services/storage_service.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_account_store.dart';
import '../../helpers/bitcoin_memory_store.dart';

const wallet = '0xAbC';
const address = 'GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6';
const vaultKey = 'stellar_vault_v1_0xabc_0';
const manifest = 'stellar_manifest_v1_0xabc';
const publicKey = 'stellar_public_v1_0xabc';

class _Memory extends MemoryStore {
  int? interrupt;
  bool offline = false;
  @override
  Future<String?> read({required String key}) {
    if (offline) throw StateError('Unexpected secure read');
    return super.read(key: key);
  }

  @override
  Future<void> write({required String key, required String value}) {
    if (writes.length == interrupt) throw StateError('secret-wrapping-data');
    return super.write(key: key, value: value);
  }
}

StellarVaultRecord sealed({String g = address, int marker = 7}) =>
    StellarVaultRecord(
      g,
      jsonEncode({
        'version': 1,
        'algorithm': 'AES-256-GCM',
        'family': 'stellar',
        'address': g,
        'nonce_hex': 'ab' * 12,
        'ciphertext_hex': 'cd' * 48,
      }),
      Uint8List.fromList(List.filled(32, marker)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Memory memory;
  late SharedPreferences prefs;
  late StorageService storage;
  late StellarAccountStore store;
  late Object gen;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    memory = _Memory();
    storage = StorageService(secureStore: memory, sharedPreferences: prefs);
    store = storage.stellarAccounts;
    gen = store.capture(wallet);
  });

  Future<bool> create() =>
      store.createIfAbsent(wallet, 0, sealed(), generation: gen);
  Future<StellarVaultRecord?> read() => store.read(wallet, 0, generation: gen);
  Future<void> admit(StellarNetwork network) => store.publicStore.admit(
    wallet,
    generation: gen,
    index: 0,
    gAddress: address,
    admission: (
      network: network,
      admittedAt: DateTime.utc(2026, 12, 20),
      policyStage: 'internal',
    ),
  );

  test(
    'two facades serialize creation, preserve the first record and wipe the read copy',
    () async {
      final results = await Future.wait([
        create(),
        storage.stellarAccounts.createIfAbsent(
          '0xabc',
          0,
          sealed(marker: 8),
          generation: gen,
        ),
      ]);
      expect(results, [true, false]);
      expect(memory.writes.where((k) => k == vaultKey), hasLength(1));
      final record = (await read())!;
      expect(record.wrappingKey, everyElement(7));
      record.wipe();
      expect(record.wrappingKey, everyElement(0));
      expect((await read())!.wrappingKey, everyElement(7));
      expect(prefs.getKeys(), isEmpty);
    },
  );

  for (final step in [0, 1, 2]) {
    test(
      'recover interruption at write $step without replacing saved ciphertext',
      () async {
        memory.interrupt = step;
        await expectLater(
          create(),
          throwsA(
            isA<StateError>().having(
              (e) => e.toString(),
              'redaction',
              isNot(contains('secret-wrapping-data')),
            ),
          ),
        );
        memory.interrupt = null;
        expect(await read(), step == 2 ? isNotNull : isNull);
        expect(await create(), step != 2);
        expect(memory.writes.where((k) => k == vaultKey), hasLength(1));
      },
    );
  }

  test(
    'readback failure, corrupt records and mismatched accounts fail closed',
    () async {
      memory.dropWrites = true;
      await expectLater(create(), throwsStateError);
      memory.dropWrites = false;
      await create();
      await expectLater(
        store.createIfAbsent(
          wallet,
          0,
          sealed(g: 'G${'A' * 55}'),
          generation: gen,
        ),
        throwsStateError,
      );
      final before = memory.writes.length;
      memory.values[vaultKey] = memory.values[vaultKey]!.replaceAll(
        'stellar',
        'bitcoin',
      );
      await expectLater(read(), throwsFormatException);
      await expectLater(create(), throwsFormatException);
      memory.values.remove(vaultKey);
      await expectLater(read(), throwsStateError);
      await expectLater(create(), throwsStateError);
      expect(memory.writes, hasLength(before));
    },
  );

  test(
    'offline display requires network admission and never reads secure storage',
    () async {
      await create();
      memory.offline = true;
      await admit(StellarNetwork.testnet);
      final public = storage.stellarAccounts.publicStore;
      expect(await public.read(wallet, StellarNetwork.pubnet), isNull);
      await admit(StellarNetwork.pubnet);
      for (final network in StellarNetwork.values) {
        final info = (await public.read('0xabc', network))!;
        expect(info.gAddress, address);
        expect(info.admission.network, network);
      }
      expect(prefs.getKeys(), {publicKey});
      expect(prefs.getString(publicKey), isNot(contains('wrappingKey')));
      await prefs.setString(publicKey, '{}');
      await expectLater(
        public.read(wallet, StellarNetwork.pubnet),
        throwsFormatException,
      );
    },
  );

  test('stale writes cannot revive removed custody or public data', () async {
    await create();
    await admit(StellarNetwork.testnet);
    memory.dropDeletes = true;
    await expectLater(store.deleteWallet(wallet), throwsStateError);
    gen = store.capture(wallet);
    await expectLater(read(), throwsStateError);
    memory.dropDeletes = false;
    await storage.stellarAccounts.deleteWallet(wallet);
    await expectLater(create(), throwsStateError);
    await expectLater(admit(StellarNetwork.testnet), throwsStateError);
    expect(memory.values, isEmpty);
    expect(prefs.containsKey(publicKey), isFalse);
  });

  test('corrupt manifest does not prevent scoped wallet removal', () async {
    await storage.saveWallet(
      address: wallet,
      privateKey: 'fixture',
      walletName: 'A',
      origin: WalletOrigin.derived,
      derivationIndex: 0,
    );
    await storage.saveWallet(
      address: '0xdef',
      privateKey: 'other',
      walletName: 'B',
      origin: WalletOrigin.imported,
    );
    await create();
    await admit(StellarNetwork.pubnet);
    memory.values[manifest] = '{';
    memory.values['stellar_journal_v1_0xabc_stellar:pubnet'] = 'pending';
    memory.values['stellar_vault_v1_0xdef_0'] = 'keep';
    await expectLater(read(), throwsFormatException);
    await storage.removeWalletAccount(wallet);
    expect((await storage.getWalletAccounts()).single.address, '0xdef');
    expect(memory.values.keys.where((k) => k.startsWith('stellar_')), [
      'stellar_vault_v1_0xdef_0',
    ]);
    expect(prefs.containsKey(publicKey), isFalse);
  });

  test(
    'removal cleans only this wallet and reset revokes pending work',
    () async {
      await storage.saveWallet(
        address: wallet,
        privateKey: 'fixture',
        walletName: 'First',
        origin: WalletOrigin.derived,
        derivationIndex: 0,
      );
      await storage.saveWallet(
        address: '0xdef',
        privateKey: 'other',
        walletName: 'Other',
        origin: WalletOrigin.imported,
      );
      await create();
      await admit(StellarNetwork.pubnet);
      memory.values['stellar_journal_v1_0xabc_stellar:pubnet'] = 'test';
      memory.values['stellar_journal_archive_v1_0xabc_stellar:testnet'] =
          'test';
      memory.values['stellar_journal_v1_0xdef_stellar:testnet'] = 'keep';
      await storage.removeWalletAccount(wallet);
      expect(memory.values.keys.where((k) => k.startsWith('stellar_')), [
        'stellar_journal_v1_0xdef_stellar:testnet',
      ]);
      expect(prefs.containsKey(publicKey), isFalse);
      expect(memory.values.containsKey(manifest), isFalse);
      gen = store.capture(wallet);
      await storage.clearAll();
      await expectLater(create(), throwsStateError);
      expect(memory.values, isEmpty);
      expect(prefs.getKeys(), isEmpty);
    },
  );
}
