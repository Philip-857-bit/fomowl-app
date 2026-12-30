import 'dart:math';
import 'dart:typed_data';

import '../models/bitcoin_account_state.dart';
import '../models/wallet_account.dart';
import '../src/rust/api/bitcoin_signing_account.dart' as btc_signing;
import '../src/rust/api/bitcoin_single_key.dart' as btc_single;
import '../src/rust/api/bitcoin_vault.dart' as btc_vault;
import 'bitcoin/bitcoin_native_crypto.dart';
import 'bitcoin/bitcoin_protected_record.dart';
import 'stellar/crypto/stellar_native_crypto.dart';
import 'storage_service.dart';

/// Auth-challenge signing and authenticated secret export helpers for
/// standalone Stellar (`S...`) and Bitcoin (`WIF`/`xprv`) wallets.
class WalletStandaloneAuthExportService {
  WalletStandaloneAuthExportService({StorageService? storage})
    : _storage = storage ?? StorageService();

  final StorageService _storage;
  static const _stellarCrypto = StellarNativeCrypto();

  Future<String> signStellarAuthChallenge(
    String gAddress,
    String message,
  ) async {
    final token = _storage.stellarAccounts.capture(gAddress);
    final record = await _storage.stellarAccounts.read(
      gAddress,
      0,
      generation: token,
    );
    if (record == null) {
      throw StateError('Stellar wallet vault is unavailable.');
    }
    try {
      return await _stellarCrypto.signAuthChallenge(
        address: gAddress,
        encryptedVault: record.encryptedVault,
        key: record.wrappingKey,
        message: message,
      );
    } finally {
      record.wipe();
    }
  }

  Future<String> signBitcoinAuthChallenge(
    String btcAddress,
    String message,
  ) async {
    final network = btcAddress.trim().toLowerCase().startsWith('tb1')
        ? BitcoinProductNetwork.testnet4
        : BitcoinProductNetwork.mainnet;
    final singleMeta = await _storage.bitcoinAccounts.readSingleKeyMetadata(
      btcAddress,
      network,
    );
    if (singleMeta != null) {
      return _storage.bitcoinAccounts.withSingleKeyRecord(btcAddress, network, (
        record,
      ) async {
        final signer = await btc_single.openBitcoinSingleKeyVault(
          account: btc_single.BitcoinSingleKeyAccountDto(
            network: NativeBitcoinCrypto.networkDto(network),
            address: singleMeta.address,
            publicKeyHex: singleMeta.publicKeyHex,
          ),
          encryptedVault: record.encryptedVault,
          wrappingKey: record.wrappingKey,
        );
        try {
          return await signer.signAuthChallenge(message: message);
        } finally {
          await signer.close();
          signer.dispose();
        }
      });
    }
    final wallet = (await _storage.getWalletAccounts())
        .where((w) => w.address.toLowerCase() == btcAddress.toLowerCase())
        .firstOrNull;
    final slot = BitcoinAccountSlot(
      walletIdentity: btcAddress,
      network: network,
      accountIndex: wallet?.derivationIndex ?? 0,
      purpose: BitcoinPurpose.bip84,
    );
    return _storage.bitcoinAccounts.withRecord(slot, (record) async {
      final signer = await btc_signing.openBitcoinSigningAccount(
        account: NativeBitcoinCrypto.accountDto(record.state.metadata),
        encryptedVault: record.encryptedVault,
        wrappingKey: record.wrappingKey,
      );
      try {
        return await signer.signAuthChallenge(message: message);
      } finally {
        await signer.close();
        signer.dispose();
      }
    });
  }

  Future<String> exportStellarSecret(String gAddress, int index) async {
    final token = _storage.stellarAccounts.capture(gAddress);
    final record = await _storage.stellarAccounts.read(
      gAddress,
      index,
      generation: token,
    );
    if (record == null) {
      throw StateError('Stellar wallet vault is unavailable.');
    }
    try {
      return await _stellarCrypto.exportSecret(
        record.gAddress,
        record.encryptedVault,
        record.wrappingKey,
      );
    } finally {
      record.wipe();
    }
  }

  Future<String> exportBitcoinSecret(WalletAccount account) async {
    final network = account.address.toLowerCase().startsWith('tb1')
        ? BitcoinProductNetwork.testnet4
        : BitcoinProductNetwork.mainnet;
    final single = await _storage.bitcoinAccounts.readSingleKeyMetadata(
      account.address,
      network,
    );
    if (single != null) {
      return _storage.bitcoinAccounts.withSingleKeyRecord(
        account.address,
        network,
        (record) => btc_single.exportBitcoinSingleKeyWif(
          account: btc_single.BitcoinSingleKeyAccountDto(
            network: NativeBitcoinCrypto.networkDto(network),
            address: single.address,
            publicKeyHex: single.publicKeyHex,
          ),
          encryptedVault: record.encryptedVault,
          wrappingKey: record.wrappingKey,
        ),
      );
    }
    final slot = BitcoinAccountSlot(
      walletIdentity: account.address,
      network: network,
      accountIndex: account.derivationIndex ?? 0,
      purpose: BitcoinPurpose.bip84,
    );
    return _storage.bitcoinAccounts.withRecord(
      slot,
      (record) => btc_vault.exportBitcoinVaultXprv(
        account: NativeBitcoinCrypto.accountDto(record.state.metadata),
        encryptedVault: record.encryptedVault,
        wrappingKey: record.wrappingKey,
      ),
    );
  }
}

Uint8List randomVaultWrappingKey32() {
  final rng = Random.secure();
  final bytes = Uint8List(32);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = rng.nextInt(256);
  }
  return bytes;
}

void wipeKeyBytes(Uint8List bytes) => bytes.fillRange(0, bytes.length, 0);
