import 'dart:math';
import 'dart:typed_data';

import '../models/bitcoin_account_state.dart';
import '../models/stellar/network.dart';
import '../models/wallet_account.dart';
import '../src/rust/api/bitcoin_account.dart' as btc_account;
import '../src/rust/api/bitcoin_signing_account.dart' as btc_signing;
import '../src/rust/api/bitcoin_single_key.dart' as btc_single;
import '../src/rust/api/bitcoin_vault.dart' as btc_vault;
import 'bitcoin/bitcoin_native_crypto.dart';
import 'bitcoin/bitcoin_protected_record.dart';
import 'bitcoin/bitcoin_rollout_service.dart';
import 'bitcoin/bitcoin_single_key_record.dart';
import 'native_crypto.dart';
import 'stellar/account/stellar_account_store.dart';
import 'stellar/crypto/stellar_native_crypto.dart';
import 'storage_service.dart';

/// Standalone private-key wallet import, backend auth challenge signing, and
/// authenticated recovery export for Stellar (`S...`) and Bitcoin (`WIF` or
/// `xprv`/`zprv`/`tprv`/`vprv`) without touching `WalletAccount.addressesByFamily`.
class WalletStandaloneImportService {
  WalletStandaloneImportService({StorageService? storage})
    : _storage = storage ?? StorageService();

  final StorageService _storage;
  static const _stellarCrypto = StellarNativeCrypto();
  static const _bitcoinCrypto = NativeBitcoinCrypto();

  static Uint8List _randomKey32() {
    final rng = Random.secure();
    final bytes = Uint8List(32);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = rng.nextInt(256);
    }
    return bytes;
  }

  static void _wipe(Uint8List bytes) => bytes.fillRange(0, bytes.length, 0);

  Future<Map<String, String>> importStellarSecretSeed(
    String secretSeed, {
    String? walletName,
  }) async {
    final trimmed = secretSeed.trim();
    if (!RegExp(r'^S[A-Z2-7]{55}$').hasMatch(trimmed)) {
      throw const FormatException(
        'Invalid Stellar secret key. Expected a 56-character key starting with S.',
      );
    }
    final wrappingKey = _randomKey32();
    try {
      final sealed = await _stellarCrypto.sealSecretSeed(trimmed, wrappingKey);
      final gAddress = sealed.address;
      final existing = await _storage.getWalletAccounts();
      if (existing.any(
        (a) => a.address.toLowerCase() == gAddress.toLowerCase(),
      )) {
        throw Exception(
          'This Stellar wallet is already in Owllet. Switch to the existing account instead.',
        );
      }
      final token = _storage.stellarAccounts.capture(gAddress);
      await _storage.stellarAccounts.createIfAbsent(
        gAddress,
        0,
        StellarVaultRecord(gAddress, sealed.encryptedVault, wrappingKey),
        generation: token,
        stillValid: () => true,
      );
      final now = DateTime.now().toUtc();
      await _storage.stellarAccounts.publicStore.admit(
        gAddress,
        generation: token,
        index: 0,
        gAddress: gAddress,
        admission: (
          network: StellarNetwork.pubnet,
          admittedAt: now,
          policyStage: 'enabled',
        ),
      );
      if (BitcoinRolloutPolicy.buildAudience !=
          BitcoinBuildAudience.production) {
        await _storage.stellarAccounts.publicStore.admit(
          gAddress,
          generation: token,
          index: 0,
          gAddress: gAddress,
          admission: (
            network: StellarNetwork.testnet,
            admittedAt: now,
            policyStage: 'enabled',
          ),
        );
      }
      await _storage.saveWallet(
        address: gAddress,
        privateKey: '',
        walletName: walletName ?? 'Stellar Wallet',
        origin: WalletOrigin.imported,
        derivationIndex: 0,
      );
      return {'address': gAddress, 'networkKey': StellarNetwork.pubnet.networkKey};
    } finally {
      _wipe(wrappingKey);
    }
  }

  Future<Map<String, String>> importBitcoinKey(
    String secretInput, {
    String? walletName,
  }) async {
    final trimmed = secretInput.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Enter a Bitcoin private key.');
    }
    if (trimmed.startsWith('xprv') ||
        trimmed.startsWith('zprv') ||
        trimmed.startsWith('tprv') ||
        trimmed.startsWith('vprv')) {
      final isMainnet =
          trimmed.startsWith('xprv') || trimmed.startsWith('zprv');
      final network = isMainnet
          ? BitcoinProductNetwork.mainnet
          : BitcoinProductNetwork.testnet4;
      return _importBitcoinExtendedKey(
        trimmed,
        network,
        walletName: walletName,
      );
    }
    if (trimmed.startsWith('5') || trimmed.startsWith('9')) {
      throw const FormatException(
        'Uncompressed Bitcoin WIF keys are not supported for Native SegWit (bc1q). '
        'Please use a compressed WIF (K/L) or HD key (xprv/zprv).',
      );
    }
    if (trimmed.startsWith('K') ||
        trimmed.startsWith('L') ||
        trimmed.startsWith('c')) {
      final network = trimmed.startsWith('c')
          ? BitcoinProductNetwork.testnet4
          : BitcoinProductNetwork.mainnet;
      return _importBitcoinWif(trimmed, network, walletName: walletName);
    }
    throw const FormatException(
      'Invalid Bitcoin private key format. Enter a compressed WIF (K/L/c) '
      'or extended key (xprv/zprv/tprv/vprv).',
    );
  }

  Future<Map<String, String>> _importBitcoinExtendedKey(
    String xprv,
    BitcoinProductNetwork network, {
    String? walletName,
  }) async {
    final wrappingKey84 = await NativeCrypto.generateVaultWrappingKey();
    Uint8List? wrappingKey86;
    try {
      final netDto = NativeBitcoinCrypto.networkDto(network);
      final sealed84 = await btc_vault.sealBitcoinImportedXprv(
        xprv: xprv,
        network: netDto,
        purpose: btc_account.BitcoinPurposeDto.bip84,
        wrappingKey: wrappingKey84,
      );
      final meta84 = NativeBitcoinCrypto.metadata(sealed84.account);
      final primaryAddress = await _bitcoinCrypto.deriveAddress(
        meta84,
        BitcoinKeychain.receive,
        0,
      );
      await _ensureNotDuplicate(primaryAddress, 'Bitcoin');
      await _storage.bitcoinAccounts.activateWallet(primaryAddress);
      final rec84 = ProtectedBitcoinRecord(
        walletIdentity: primaryAddress,
        state: BitcoinPurposeAccountState(metadata: meta84),
        encryptedVault: sealed84.encryptedVault,
        wrappingKey: wrappingKey84,
      );
      await _storage.bitcoinAccounts.createIfAbsent(
        BitcoinAccountSlot(
          walletIdentity: primaryAddress,
          network: network,
          accountIndex: meta84.accountIndex,
          purpose: BitcoinPurpose.bip84,
        ),
        rec84,
      );
      if (sealed84.isRoot) {
        wrappingKey86 = await NativeCrypto.generateVaultWrappingKey();
        final sealed86 = await btc_vault.sealBitcoinImportedXprv(
          xprv: xprv,
          network: netDto,
          purpose: btc_account.BitcoinPurposeDto.bip86,
          wrappingKey: wrappingKey86,
        );
        final meta86 = NativeBitcoinCrypto.metadata(sealed86.account);
        final rec86 = ProtectedBitcoinRecord(
          walletIdentity: primaryAddress,
          state: BitcoinPurposeAccountState(metadata: meta86),
          encryptedVault: sealed86.encryptedVault,
          wrappingKey: wrappingKey86,
        );
        await _storage.bitcoinAccounts.createIfAbsent(
          BitcoinAccountSlot(
            walletIdentity: primaryAddress,
            network: network,
            accountIndex: meta86.accountIndex,
            purpose: BitcoinPurpose.bip86,
          ),
          rec86,
        );
      }
      await _storage.saveWallet(
        address: primaryAddress,
        privateKey: '',
        walletName: walletName ?? 'Bitcoin Wallet',
        origin: WalletOrigin.imported,
        derivationIndex: meta84.accountIndex,
      );
      await _storage.setWalletBitcoinSupport(primaryAddress, true);
      return {'address': primaryAddress, 'networkKey': network.networkKey};
    } finally {
      _wipe(wrappingKey84);
      if (wrappingKey86 != null) _wipe(wrappingKey86);
    }
  }

  Future<Map<String, String>> _importBitcoinWif(
    String wif,
    BitcoinProductNetwork network, {
    String? walletName,
  }) async {
    final wrappingKey = await NativeCrypto.generateVaultWrappingKey();
    try {
      final sealed = await btc_single.sealBitcoinWif(
        wif: wif,
        network: NativeBitcoinCrypto.networkDto(network),
        wrappingKey: wrappingKey,
      );
      final address = sealed.account.address;
      await _ensureNotDuplicate(address, 'Bitcoin');
      await _storage.bitcoinAccounts.activateWallet(address);
      final record = ProtectedBitcoinSingleKeyRecord(
        walletIdentity: address,
        metadata: BitcoinSingleKeyMetadata(
          network: network,
          address: address,
          publicKeyHex: sealed.account.publicKeyHex,
        ),
        encryptedVault: sealed.encryptedVault,
        wrappingKey: wrappingKey,
      );
      await _storage.bitcoinAccounts.saveSingleKeyRecord(record);
      await _storage.saveWallet(
        address: address,
        privateKey: '',
        walletName: walletName ?? 'Bitcoin Wallet',
        origin: WalletOrigin.imported,
      );
      await _storage.setWalletBitcoinSupport(address, true);
      return {'address': address, 'networkKey': network.networkKey};
    } finally {
      _wipe(wrappingKey);
    }
  }

  Future<void> _ensureNotDuplicate(String address, String label) async {
    final existing = await _storage.getWalletAccounts();
    if (existing.any((a) => a.address.toLowerCase() == address.toLowerCase())) {
      throw Exception(
        'This $label wallet is already in Owllet. Switch to the existing account instead.',
      );
    }
  }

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
      return _storage.bitcoinAccounts.withSingleKeyRecord(
        btcAddress,
        network,
        (record) async {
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
        },
      );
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
