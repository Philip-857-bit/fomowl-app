import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/l10n/app_localizations.dart';
import 'package:fomowl_wallet/models/bitcoin_account_state.dart';
import 'package:fomowl_wallet/models/bitcoin_discovery.dart';
import 'package:fomowl_wallet/models/bitcoin_network_data.dart';
import 'package:fomowl_wallet/models/bitcoin_wallet_balance.dart';
import 'package:fomowl_wallet/models/chain.dart';
import 'package:fomowl_wallet/models/wallet_account.dart';
import 'package:fomowl_wallet/screens/onboarding/import_private_key_screen.dart';
import 'package:fomowl_wallet/services/bitcoin/bitcoin_single_key_record.dart';
import 'package:fomowl_wallet/services/stellar/network/stellar_http_transport.dart';

void main() {
  const validG =
      'GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6';
  const validBtc = 'bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu';
  const validPubHex =
      '0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798';

  test('WalletAccount standalone Stellar & Bitcoin preserve Property 4', () {
    final stellar = WalletAccount(
      address: validG,
      name: 'My Stellar',
      origin: WalletOrigin.imported,
      derivationIndex: 0,
      createdAt: DateTime.utc(2026),
      supportsBitcoin: true,
    );
    expect(stellar.isStandaloneStellar, isTrue);
    expect(stellar.isStandaloneBitcoin, isFalse);
    expect(stellar.supportsBitcoin, isFalse);
    expect(stellar.addressesByFamily, isEmpty);
    expect(stellar.toJson()['addressesByFamily'], isEmpty);

    final btc = WalletAccount(
      address: validBtc,
      name: 'My BTC',
      origin: WalletOrigin.imported,
      createdAt: DateTime.utc(2026),
      supportsBitcoin: true,
    );
    expect(btc.isStandaloneBitcoin, isTrue);
    expect(btc.isStandaloneStellar, isFalse);
    expect(btc.supportsFamily(ChainFamily.bitcoin), isTrue);
    expect(btc.addressesByFamily, isEmpty);
    expect(btc.toJson()['supportsBitcoin'], isTrue);
    expect(btc.toJson()['addressesByFamily'], isEmpty);

    // Roundtrip fromJson preserves standalone Bitcoin flag
    final restored = WalletAccount.fromJson(btc.toJson());
    expect(restored.supportsFamily(ChainFamily.bitcoin), isTrue);
    expect(restored.addressesByFamily, isEmpty);
  });

  test('StellarHttpTransport accepts uppercase G... and rejects lowercase', () {
    final transport = StellarHttpTransport(
      validG,
      allowed: (_, _) => true,
    );
    expect(transport.walletIdentity, validG);
    transport.dispose();

    expect(
      () => StellarHttpTransport(
        validG.toLowerCase(),
        allowed: (_, _) => true,
      ),
      throwsA(anything),
    );
  });

  test('ProtectedBitcoinSingleKeyRecord encode/decode roundtrip', () {
    final record = ProtectedBitcoinSingleKeyRecord(
      walletIdentity: validBtc,
      metadata: BitcoinSingleKeyMetadata(
        network: BitcoinProductNetwork.mainnet,
        address: validBtc,
        publicKeyHex: validPubHex,
      ),
      encryptedVault: '{"version":1,"ciphertext":"abc"}',
      wrappingKey: Uint8List.fromList(List.filled(32, 7)),
    );
    final decoded = ProtectedBitcoinSingleKeyRecord.decode(record.encode());
    expect(decoded.walletIdentity, validBtc);
    expect(decoded.metadata, record.metadata);
    expect(decoded.encryptedVault, record.encryptedVault);
    expect(decoded.wrappingKey.length, 32);
    decoded.dispose();
    record.dispose();
  });

  test('BitcoinWalletSnapshot computes single-key balances without xpub', () {
    final single = BitcoinSingleKeyMetadata(
      network: BitcoinProductNetwork.mainnet,
      address: validBtc,
      publicKeyHex: validPubHex,
    );
    final activity = BitcoinAddressActivity.fromJson({
      'address': validBtc,
      'used': true,
      'confirmedBalanceSats': 50000,
      'mempoolBalanceSats': 5000,
      'txCount': 2,
      'utxos': [
        {
          'txid': '11' * 32,
          'vout': 0,
          'valueSats': 50000,
          'scriptPubkeyHex': '0014${'00' * 20}',
          'address': validBtc,
          'confirmed': true,
          'blockHeight': 800000,
        },
      ],
    });
    final snapshot = BitcoinWalletSnapshot(
      BitcoinDiscoverySnapshot(
        state: BitcoinWalletAccountState.singleKey(
          walletIdentity: validBtc,
          network: BitcoinProductNetwork.mainnet,
        ),
        ownership: const {},
        activity: {validBtc: activity},
        scannedAt: DateTime.utc(2026),
        singleKeyAccount: single,
      ),
    );
    expect(snapshot.totalSats, BigInt.from(55000));
    expect(snapshot.spendableSats, BigInt.from(50000));
  });

  testWidgets('ImportPrivateKeyScreen displays all 5 chain chips', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ImportPrivateKeyScreen(),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in ['EVM', 'Bitcoin', 'Solana', 'Tron', 'Stellar']) {
      expect(find.text(label), findsOneWidget);
    }
  });
}
