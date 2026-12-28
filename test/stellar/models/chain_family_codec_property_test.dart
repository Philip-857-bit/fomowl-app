import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/chain.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/wallet_account.dart';
import 'package:fomowl_wallet/services/blockchain_service.dart';
import 'package:fomowl_wallet/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Feature: stellar-native-integration, Property 4
  test('legacy EVM keys survive, unknown prefixes never select EVM', () {
    final random = Random(42);
    for (var n = 0; n < 256; n++) {
      final id = random.nextInt(1 << 30);
      final prefix = 'unknown$id';
      expect(NetworkKey.familyOf('$id'), ChainFamily.evm);
      expect(NetworkKey.evmChainIdOf('$id'), id);
      expect(NetworkKey.tryFamilyOf('eip155:$id'), ChainFamily.evm);
      expect(NetworkKey.evmChainIdOf('eip155:$id'), id);
      expect(NetworkKey.tryFamilyOf('eip155:invalid'), isNull);
      expect(NetworkKey.evmChainIdOf(NetworkKey.evm(id)), id);
      expect(ChainFamilyCodec.tryFromWireValue(prefix), isNull);
      expect(
        () => NetworkKey.familyOf('$prefix:mainnet'),
        throwsFormatException,
      );
    }
    for (final f in ChainFamily.values) {
      expect(ChainFamilyCodec.fromWireValue(f.wireValue), f);
    }
    for (final key in [null, '', '  ']) {
      expect(NetworkKey.familyOf(key), ChainFamily.evm);
    }
    expect(() => NetworkKey.stellar('mainnet'), throwsFormatException);
    expect(() => NetworkKey.familyOf('stellar:mainnet'), throwsFormatException);
    expect(NetworkKey.familyOf('stellar:pubnet'), ChainFamily.stellar);
    expect(NetworkKey.familyOf('stellar:testnet'), ChainFamily.stellar);
  });

  test('independent compatibility fixture family decisions', () {
    final fixture =
        jsonDecode(
              File(
                'test/fixtures/stellar/acceptance/compatibility/storage-and-policy.json',
              ).readAsStringSync(),
            )
            as Map;
    final cases = fixture['familyDecoding'] as List;
    expect(cases, isNotEmpty);
    for (final row in cases) {
      final input = row['input'] as Map;
      final expected = row['expected'] as Map;
      final family = input.containsKey('networkKey')
          ? NetworkKey.tryFamilyOf(input['networkKey']?.toString())
          : ChainFamilyCodec.tryFromWireValue(input['family']?.toString());
      expect(family?.wireValue, expected['family'], reason: row['id']);
    }
  });

  test('mixed catalogs drop unknown and Stellar data before decoding', () {
    for (final key in ['stellar:pubnet', 'cosmos:hub']) {
      expect(NetworkKey.isLegacyEntry({'networkKey': key}), isFalse);
      expect(
        NetworkKey.isLegacyEntry({'networkKey': ''}, fallback: key),
        isFalse,
      );
      expect(EvmChain.isEvmEntry({'networkKey': key, 'chainId': 1}), isFalse);
    }
    expect(EvmChain.isEvmEntry({'family': 'solana'}), isFalse);
    expect(EvmChain.isEvmEntry({'chainId': 1}), isTrue);
    expect(NetworkKey.isLegacyEntry({'family': 'tron'}), isTrue);
  });

  test('addresses cannot contaminate EVM identity on downgrade', () {
    final wallet = WalletAccount.fromJson({
      'address': '0x123',
      'addressesByFamily': {
        'cosmos': 'junk',
        'stellar': 'GTEST',
        'solana': 'sol',
      },
    });
    expect(wallet.addressesByFamily, {
      ChainFamily.evm: '0x123',
      ChainFamily.solana: 'sol',
    });
    expect(wallet.supportsFamily(ChainFamily.stellar), isFalse);
    expect(wallet.toJson()['addressesByFamily'], {
      'evm': '0x123',
      'solana': 'sol',
    });
  });

  test(
    'isolated selection respects admission and leaves legacy keys unchanged',
    () async {
      SharedPreferences.setMockInitialValues({
        'active_network_key': 'evm:56',
        'enabled_chain_families': '["solana","stellar","cosmos"]',
      });
      final prefs = await SharedPreferences.getInstance();
      final store = StorageService(sharedPreferences: prefs);
      expect(await store.getEnabledChainFamilies(), {ChainFamily.solana});
      await store.setEnabledChainFamilies({
        ChainFamily.tron,
        ChainFamily.stellar,
      });
      expect(prefs.getString('enabled_chain_families'), '["tron"]');
      await store.setEnabledChainFamilies({ChainFamily.stellar});
      expect(await store.getEnabledChainFamilies(), {ChainFamily.tron});
      final chain = BlockchainService();
      addTearDown(chain.dispose);
      final key = chain.activeNetworkKey;
      chain.setActiveNetworkKey('stellar:pubnet');
      chain.setActiveNetworkKey('cosmos:hub');
      expect(chain.activeNetworkKey, key);
      final selection = chain.stellarSelection;
      const allowed = {StellarNetwork.pubnet};
      expect(
        await selection.select(StellarNetwork.testnet, admitted: allowed),
        isFalse,
      );
      expect(
        await selection.select(StellarNetwork.pubnet, admitted: allowed),
        isTrue,
      );
      expect(await selection.read(admitted: allowed), StellarNetwork.pubnet);
      expect(await selection.read(admitted: {}), isNull);
      expect(prefs.getString('active_network_key'), 'evm:56');
      expect(await selection.clear(), isTrue);
      expect(await selection.read(admitted: allowed), isNull);
    },
  );
}
