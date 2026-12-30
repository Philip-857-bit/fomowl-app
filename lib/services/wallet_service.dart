import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' as pkg_crypto;

import 'package:flutter/foundation.dart';
import 'package:wallet/wallet.dart';
import 'package:web3dart/web3dart.dart';
import 'package:hex/hex.dart';
import 'http_client_service.dart';
import 'package:hex/hex.dart' as pkg_hex;

import '../config/app_environment.dart';
import '../models/chain.dart';
import '../models/wallet_account.dart';
import '../models/bitcoin_account_state.dart';
import 'bitcoin/bitcoin_provisioning_service.dart';
import 'bitcoin/bitcoin_seed_wallet_initializer.dart';
import 'bitcoin/bitcoin_seed_account_discovery.dart';
import 'bitcoin/bitcoin_host_availability.dart';
import 'storage_service.dart';
import 'stellar/account/stellar_provisioning_service.dart';
import 'stellar/account/stellar_wallet_safety.dart';
import 'stellar/discovery/stellar_catch_up_scan.dart';
import 'stellar/discovery/stellar_discovery_probe.dart';
import 'stellar/discovery/stellar_index_evidence.dart';
import 'stellar/discovery/stellar_discovery_record_store.dart';
import 'seed_account_activity_service.dart';
import 'discovery/discovery_save_guard.dart';
import '../utils/amount_utils.dart';
import '../utils/app_error_utils.dart';
import 'native_crypto.dart';
import 'evm_transaction_service.dart';
import 'evm_fee_service.dart';
import '../models/evm_fee_quote.dart';
import '../models/evm_outbound_transaction.dart';
import 'evm_outbound_store.dart';
import 'evm_replacement_service.dart';
import 'wallet_vault_service.dart';
import 'wallet_standalone_import_service.dart';
import '../src/rust/api/wallet_vault.dart' as rust_vault;

part 'discovery/seed_account_scan.dart';
part 'discovery/seed_activity_lookup.dart';

typedef SeedAccountActivityChecker =
    Future<bool> Function({
      required String evmAddress,
      required String solanaAddress,
      required String tronAddress,
      required int derivationIndex,
    });

typedef EvmTypedDataSigner =
    Future<String> Function({
      required EvmSigningAccount account,
      required String jsonData,
    });

enum SeedDiscoveryStatus { idle, searching, paused }

/// Wallet Service
/// Handles wallet creation, import, and key management
class WalletService {
  WalletService({
    StorageService? storageService,
    SeedAccountActivityChecker? seedAccountActivityChecker,
    BitcoinSeedDiscoveryApi? bitcoinSeedDiscovery,
    bool Function()? bitcoinDiscoveryEnabled,
    Web3Client Function(String rpcUrl)? web3ClientFactory,
    EvmTypedDataSigner? typedDataSigner,
  }) : _storage = storageService ?? StorageService(),
       _seedAccountActivityChecker = seedAccountActivityChecker,
       _bitcoinSeedDiscoveryOverride = bitcoinSeedDiscovery,
       _bitcoinDiscoveryEnabled =
           bitcoinDiscoveryEnabled ?? (() => BitcoinHostAvailability.mainnet),
       _web3ClientFactory = web3ClientFactory,
       _typedDataSigner =
           typedDataSigner ??
           (({required account, required jsonData}) =>
               account.signTypedData(jsonData));

  final StorageService _storage;
  StellarWalletSafety get stellarSafety => StellarWalletSafety(_storage);
  final SeedAccountActivityChecker? _seedAccountActivityChecker;
  final BitcoinSeedDiscoveryApi? _bitcoinSeedDiscoveryOverride;
  late final BitcoinSeedDiscoveryApi _bitcoinSeedDiscovery =
      _bitcoinSeedDiscoveryOverride ?? BitcoinSeedAccountDiscovery();
  final bool Function() _bitcoinDiscoveryEnabled;
  final Web3Client Function(String rpcUrl)? _web3ClientFactory;
  final EvmTypedDataSigner _typedDataSigner;
  final HttpClientService _httpClientService = HttpClientService();
  final Map<String, Web3Client> _web3Clients = {};
  Future<bool> validateMnemonic(String mnemonic) async {
    final normalizedMnemonic = normalizeMnemonic(mnemonic);
    if (normalizedMnemonic.isEmpty) return false;
    return await NativeCrypto.validateMnemonic(normalizedMnemonic);
  }

  String normalizeMnemonic(String mnemonic) {
    // Strip invisible/non-printable characters (zero-width spaces, BOM, smart
    // quotes, non-breaking spaces, punctuation, numbering, etc.) that copy-paste
    // from phones/browsers can silently inject, then normalize to English
    // BIP-39 words separated by single spaces.
    final cleaned = mnemonic
        .replaceAll(RegExp(r'[\u0000-\u001F\u007F-\u009F]'), ' ')
        .replaceAll(
          RegExp(
            r'[\u00A0\u1680\u2000-\u200F\u2028\u2029\u202F\u205F\u3000\uFEFF]',
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'[\u2018\u2019\u201A\u201B\u201C\u201D\u201E\u201F\u2032\u2033]',
          ),
          ' ',
        )
        .replaceAll(RegExp(r'[^A-Za-z]+'), ' ');
    return cleaned
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .join(' ');
  }

  /// Create wallet from mnemonic
  /// Returns: {address, privateKey, publicKey}
  Future<Map<String, String>> createWalletFromMnemonic(
    String mnemonic, {
    String? walletName,
    int derivationIndex = 0,
    String? seedGroupId,
  }) => StorageService.withWalletLock(
    () => _createWalletFromMnemonicLocked(
      mnemonic,
      walletName: walletName,
      derivationIndex: derivationIndex,
      seedGroupId: seedGroupId,
    ),
  );

  Future<Map<String, String>> _createWalletFromMnemonicLocked(
    String mnemonic, {
    String? walletName,
    int derivationIndex = 0,
    String? seedGroupId,
  }) async {
    final normalizedMnemonic = normalizeMnemonic(mnemonic);
    if (!await validateMnemonic(normalizedMnemonic)) {
      throw Exception('Invalid mnemonic phrase');
    }

    final seed = await NativeCrypto.mnemonicToSeed(normalizedMnemonic);
    late final _DerivedWalletMaterial material;
    try {
      material = await _deriveWalletMaterialFromSeed(seed, derivationIndex);
    } finally {
      seed.fillRange(0, seed.length, 0);
    }
    final resolvedSeedGroupId =
        seedGroupId ?? _seedGroupIdFromMnemonic(normalizedMnemonic);

    await _saveDerivedWalletMaterial(
      material,
      mnemonic: normalizedMnemonic,
      walletName: walletName ?? 'Wallet ${derivationIndex + 1}',
      seedGroupId: resolvedSeedGroupId,
    );

    await _storage.discoveryExclusions.remove(
      resolvedSeedGroupId,
      derivationIndex,
    );
    return material.toResult();
  }

  Future<BitcoinWalletAccountState?> ensureBitcoinAccount(
    String walletIdentity, {
    BitcoinProductNetwork network = BitcoinProductNetwork.mainnet,
    bool restoreRemovedWallet = false,
  }) => BitcoinProvisioningService(storage: _storage).ensureWallet(
    walletIdentity,
    network: network,
    restoreRemovedWallet: restoreRemovedWallet,
  );

  /// Opens the first non-excluded account. Other used accounts are
  /// found in the background by [resumeSeedAccountDiscovery].
  Future<List<Map<String, String>>> importWalletsFromMnemonic(
    String mnemonic, {
    String? walletName,
  }) async {
    final normalizedMnemonic = normalizeMnemonic(mnemonic);
    if (!await validateMnemonic(normalizedMnemonic)) {
      throw Exception('Invalid mnemonic phrase');
    }
    final seedGroupId = _seedGroupIdFromMnemonic(normalizedMnemonic);
    late final _DerivedWalletMaterial material;
    await StorageService.withWalletLock(() async {
      final index = await _importIndex(seedGroupId);
      final seed = await NativeCrypto.mnemonicToSeed(normalizedMnemonic);
      try {
        material = await _deriveWalletMaterialFromSeed(seed, index);
      } finally {
        seed.fillRange(0, seed.length, 0);
      }
      if (index == 0) {
        await _saveDerivedWalletMaterial(
          material,
          mnemonic: normalizedMnemonic,
          walletName: walletName?.trim().isNotEmpty == true
              ? walletName!.trim()
              : 'Wallet 1',
          seedGroupId: seedGroupId,
        );
      } else {
        await _storage.setActiveWallet(material.evmAddress);
      }
      await _storage.writeSeedDiscoveryLocked(seedGroupId, {
        'run': DateTime.now().microsecondsSinceEpoch,
        'from': 1,
        'unused': 0,
        'added': <int>[],
      });
    });
    unawaited(resumeSeedAccountDiscovery());
    return [material.toResult()];
  }

  /// Bumped whenever background discovery adds an account.
  static final ValueNotifier<int> accountsRevision = ValueNotifier(0);
  static final discoveryStatus = ValueNotifier(SeedDiscoveryStatus.idle);
  static Future<void>? _discovery;
  static bool _discoveryRequested = false;
  static bool _stellarRecheckPending = false;
  static bool get stellarRecheckPending => _stellarRecheckPending;

  /// Runs every unfinished search. Safe to call repeatedly; never throws.
  Future<void> resumeSeedAccountDiscovery() {
    // A run that is stopping (for example on lock) must be followed by another.
    _discoveryRequested = true;
    return _discovery ??= _drainDiscoveryRequests();
  }

  Future<_DerivedWalletMaterial> _deriveWalletMaterialFromSeed(
    Uint8List seed,
    int derivationIndex,
  ) async {
    // Derive family addresses from the same seed/account index.
    final privateKey = await NativeCrypto.deriveEvmPrivateKeyFromSeed(
      seed,
      derivationIndex,
    );
    final evmAddress = await NativeCrypto.deriveEvmAddressFromSeed(
      seed,
      derivationIndex,
    );
    final solanaAddress = await NativeCrypto.deriveSolanaAddressFromSeed(
      seed,
      derivationIndex,
    );
    final tronAddress = await NativeCrypto.deriveTronAddressFromSeed(
      seed,
      derivationIndex,
    );

    // Verify the derived key against its account address inside the shared core.
    final address = await NativeCrypto.deriveEvmAddressFromPrivateKey(
      privateKey,
    );
    if (address.toLowerCase() != evmAddress.toLowerCase()) {
      throw Exception('Derived EVM address mismatch');
    }

    final publicKey = await NativeCrypto.deriveEvmPublicKeyFromPrivateKey(
      privateKey,
    );

    return _DerivedWalletMaterial(
      derivationIndex: derivationIndex,
      privateKey: privateKey,
      evmAddress: address,
      solanaAddress: solanaAddress,
      tronAddress: tronAddress,
      publicKey: publicKey,
    );
  }

  Future<void> _saveDerivedWalletMaterial(
    _DerivedWalletMaterial material, {
    required String mnemonic,
    required String walletName,
    required String seedGroupId,
    bool makeActive = true,
  }) async {
    await _storage.saveWallet(
      makeActive: makeActive,
      address: material.evmAddress,
      privateKey: material.privateKey,
      mnemonic: mnemonic,
      walletName: walletName,
      origin: WalletOrigin.derived,
      derivationIndex: material.derivationIndex,
      seedGroupId: seedGroupId,
      addressesByFamily: {
        ChainFamily.evm: material.evmAddress,
        ChainFamily.solana: material.solanaAddress,
        ChainFamily.tron: material.tronAddress,
      },
    );
    await _initializeDerivedWallet(material.evmAddress, active: makeActive);
  }

  Future<void> _initializeDerivedWallet(String address, {bool active = true}) async {
    await migrateWalletVaults();
    await BitcoinSeedWalletInitializer(
      storage: _storage,
    ).initializeSavedSeedWallet(address);
    if (active) unawaited(ensureActiveStellar(address));
  }

  Future<void> ensureActiveStellar([String? address]) async {
    try {
      await StellarProvisioningService(_storage).ensureActive(address);
    } catch (_) {
      // Gateway availability must not prevent access to legacy wallets.
      debugPrint('Stellar provisioning deferred until next unlock');
    }
  }

  String _seedGroupIdFromMnemonic(String normalizedMnemonic) {
    final digest = pkg_crypto.sha256.convert(utf8.encode(normalizedMnemonic));
    return 'seed_${digest.toString().substring(0, 16)}';
  }

  /// Import wallet from private key
  Future<Map<String, String>> importWalletFromPrivateKey(
    String privateKey, {
    String? walletName,
  }) async {
    try {
      privateKey = privateKey.trim();

      // Remove 0x prefix if present
      if (privateKey.startsWith('0x')) {
        privateKey = privateKey.substring(2);
      }

      // Validate private key length (64 hex characters = 32 bytes)
      if (privateKey.length != 64) {
        throw Exception('Invalid private key length');
      }

      // Validate that the key contains only valid hex characters
      if (!RegExp(r'^[0-9a-fA-F]+$').hasMatch(privateKey)) {
        throw Exception('Invalid private key format: must be hexadecimal');
      }

      final address = await NativeCrypto.deriveEvmAddressFromPrivateKey(
        privateKey,
      );

      await _ensureFamilyAddressNotManaged(ChainFamily.evm, address);

      // Store wallet data securely (no mnemonic for imported private keys)
      await _storage.saveWallet(
        address: address,
        privateKey: privateKey,
        walletName: walletName ?? 'Imported Wallet',
        origin: WalletOrigin.imported,
      );

      await migrateWalletVaults();
      return {'address': address, 'privateKey': privateKey};
    } catch (e) {
      throw Exception('Failed to import wallet: ${e.toString()}');
    }
  }

  /// Import wallet from a Solana private key.
  /// Accepts multiple formats:
  ///   - 64 hex chars: 32-byte raw private key
  ///   - 128 hex chars: 64-byte keypair export
  ///   - JSON array: `[b0,b1,...,b63]` or `[b0,...,b31]`
  ///   - Base58 string: 32-byte seed or 64-byte keypair
  Future<Map<String, String>> importWalletFromSolanaKey(
    String privateKey, {
    String? walletName,
  }) async {
    try {
      privateKey = privateKey.trim();
      final keyMaterial = await NativeCrypto.normalizeSolanaPrivateKey(
        privateKey,
      );
      final hexKey = pkg_hex.HEX.encode(keyMaterial.privateKeyBytes);
      final address = keyMaterial.address;

      await _ensureFamilyAddressNotManaged(ChainFamily.solana, address);

      await _storage.saveWallet(
        address: address,
        privateKey: hexKey,
        walletName: walletName ?? 'Solana Wallet',
        origin: WalletOrigin.imported,
        addressesByFamily: {ChainFamily.solana: address},
      );
      await _storage.saveFamilyPrivateKey(
        family: ChainFamily.solana,
        address: address,
        privateKey: hexKey,
      );

      await migrateWalletVaults();
      return {'address': address, 'privateKey': hexKey};
    } catch (e) {
      throw Exception('Failed to import Solana wallet: ${e.toString()}');
    }
  }

  /// Import wallet from a 32-byte secp256k1 Tron private key (64 hex chars).
  Future<Map<String, String>> importWalletFromTronKey(
    String privateKey, {
    String? walletName,
  }) async {
    try {
      privateKey = privateKey.trim();
      if (privateKey.startsWith('0x')) {
        privateKey = privateKey.substring(2);
      }
      if (privateKey.length != 64) {
        throw Exception(
          'Invalid Tron private key length (expected 32 bytes / 64 hex chars)',
        );
      }
      if (!RegExp(r'^[0-9a-fA-F]+$').hasMatch(privateKey)) {
        throw Exception('Invalid Tron private key format: must be hexadecimal');
      }

      final address = await NativeCrypto.deriveTronAddressFromPrivateKey(
        privateKey,
      );

      await _ensureFamilyAddressNotManaged(ChainFamily.tron, address);

      await _storage.saveWallet(
        address: address,
        privateKey: privateKey,
        walletName: walletName ?? 'Tron Wallet',
        origin: WalletOrigin.imported,
        addressesByFamily: {ChainFamily.tron: address},
      );
      await _storage.saveFamilyPrivateKey(
        family: ChainFamily.tron,
        address: address,
        privateKey: privateKey,
      );

      await migrateWalletVaults();
      return {'address': address, 'privateKey': privateKey};
    } catch (e) {
      throw Exception('Failed to import Tron wallet: ${e.toString()}');
    }
  }

  Future<Map<String, String>> importWalletFromStellarKey(
    String secretSeed, {
    String? walletName,
  }) => WalletStandaloneImportService(
    storage: _storage,
  ).importStellarSecretSeed(secretSeed, walletName: walletName);

  Future<Map<String, String>> importWalletFromBitcoinKey(
    String secretInput, {
    String? walletName,
  }) => WalletStandaloneImportService(
    storage: _storage,
  ).importBitcoinKey(secretInput, walletName: walletName);

  /// Signs a wallet backend authentication challenge for EVM (`0x...`),
  /// Stellar (`G...`), or Bitcoin (`bc1...`/`tb1...`).
  Future<String> signBackendAuthChallenge(
    String walletAddress,
    String message,
  ) async {
    final trimmed = walletAddress.trim();
    if (WalletAccount.isStellarAccountAddress(trimmed)) {
      return WalletStandaloneImportService(
        storage: _storage,
      ).signStellarAuthChallenge(trimmed, message);
    }
    if (WalletAccount.isBitcoinAccountAddress(trimmed)) {
      return WalletStandaloneImportService(
        storage: _storage,
      ).signBitcoinAuthChallenge(trimmed, message);
    }
    final sig = await signMessageForAddress(trimmed, message);
    return sig.startsWith('0x') ? sig : '0x$sig';
  }

  /// Get current wallet address
  Future<String?> getCurrentWalletAddress() async {
    return await _storage.getWalletAddress();
  }

  /// Get the active wallet address for a specific network family.
  ///
  /// Existing callers should keep using [getCurrentWalletAddress] for EVM
  /// compatibility. Non-EVM families return null until the account has a
  /// derived/imported address for that family.
  Future<String?> getWalletAddressForFamily(ChainFamily family) async {
    final account = await getActiveWalletAccount();
    return account?.getWalletAddressForFamily(family);
  }

  Future<String?> getActiveAddressForFamily(ChainFamily family) {
    return getWalletAddressForFamily(family);
  }

  /// Get wallet private key (use with caution!)
  /// Prefer signing helpers for transactional/auth flows.
  Future<String?> getPrivateKey([String? address]) async {
    if (address == null || address.isEmpty) {
      return await _storage.getPrivateKey();
    }
    return await _storage.getPrivateKeyForAddress(address);
  }

  /// Exports the private key that belongs to [family] for [account].
  ///
  /// Seed-backed accounts use different derivation paths for EVM, Solana, and
  /// Tron. Solana is returned as the standard base58-encoded 64-byte keypair;
  /// EVM and Tron are returned as 32-byte hexadecimal keys.
  Future<String> exportPrivateKeyForFamily(
    WalletAccount account,
    ChainFamily family,
  ) async {
    if (family == ChainFamily.stellar) {
      return WalletStandaloneImportService(
        storage: _storage,
      ).exportStellarSecret(
        account.address,
        account.isStandaloneStellar ? 0 : (account.derivationIndex ?? 0),
      );
    }
    if (family == ChainFamily.bitcoin && account.supportsFamily(family)) {
      return WalletStandaloneImportService(
        storage: _storage,
      ).exportBitcoinSecret(account);
    }
    final familyAddress = account.getWalletAddressForFamily(family)?.trim();
    if (familyAddress == null || familyAddress.isEmpty) {
      throw Exception('This account does not support ${family.wireValue}.');
    }

    switch (family) {
      case ChainFamily.bitcoin || ChainFamily.stellar:
        throw UnsupportedError(
          'This network is unavailable for this operation.',
        );
      case ChainFamily.evm:
        final privateKey = await _storage.getPrivateKeyForAddress(
          account.address,
        );
        if (privateKey == null || privateKey.isEmpty) {
          throw Exception('EVM private key is unavailable for this account.');
        }
        final derivedAddress =
            await NativeCrypto.deriveEvmAddressFromPrivateKey(privateKey);
        if (derivedAddress.toLowerCase() != familyAddress.toLowerCase()) {
          throw Exception('Stored EVM key does not match this account.');
        }
        return privateKey.startsWith('0x')
            ? privateKey.substring(2)
            : privateKey;

      case ChainFamily.solana:
        final vault = await _storage.readVaultRecord(family, familyAddress);
        final privateKeyBytes = vault == null
            ? await _solanaPrivateKeyForAccount(account, familyAddress)
            : Uint8List.fromList(
                HEX.decode(
                  await _storage.exportVaultKey(family, familyAddress),
                ),
              );
        try {
          final publicKeyBytes = decodeBase58Bytes(familyAddress);
          if (publicKeyBytes.length != 32) {
            throw Exception('Stored Solana address is invalid.');
          }
          final derivedAddress =
              await NativeCrypto.deriveSolanaAddressFromPrivateKey(
                privateKeyBytes,
              );
          if (derivedAddress != familyAddress) {
            throw Exception('Stored Solana key does not match this account.');
          }
          return encodeBase58Bytes(
            Uint8List.fromList([
              ...privateKeyBytes.take(32),
              ...publicKeyBytes,
            ]),
          );
        } finally {
          privateKeyBytes.fillRange(0, privateKeyBytes.length, 0);
        }

      case ChainFamily.tron:
        final vault = await _storage.readVaultRecord(family, familyAddress);
        final privateKey = vault == null
            ? await _tronPrivateKeyForAccount(account, familyAddress)
            : await _storage.exportVaultKey(family, familyAddress);
        final derivedAddress =
            await NativeCrypto.deriveTronAddressFromPrivateKey(privateKey);
        if (derivedAddress != familyAddress) {
          throw Exception('Stored Tron key does not match this account.');
        }
        return privateKey.startsWith('0x')
            ? privateKey.substring(2)
            : privateKey;
    }
  }

  Future<void> _ensureFamilyAddressNotManaged(
    ChainFamily family,
    String address,
  ) async {
    final accounts = await getWalletAccounts();
    final duplicate = accounts.any((account) {
      final existing = account.getWalletAddressForFamily(family)?.trim();
      if (existing == null || existing.isEmpty) return false;
      return family == ChainFamily.evm
          ? existing.toLowerCase() == address.toLowerCase()
          : existing == address;
    });
    if (duplicate) {
      throw Exception(
        'This ${family.wireValue.toUpperCase()} wallet is already in Owllet. Switch to the existing account instead.',
      );
    }
  }

  Future<Uint8List> _solanaPrivateKeyForAccount(
    WalletAccount account,
    String familyAddress,
  ) async {
    final imported = await _storage.getLegacyFamilyPrivateKey(
      ChainFamily.solana,
      familyAddress,
    );
    if (imported != null && imported.isNotEmpty) {
      return Uint8List.fromList(pkg_hex.HEX.decode(imported));
    }
    final mnemonic = await getMnemonic(account.address);
    if (mnemonic == null || mnemonic.isEmpty) {
      throw Exception('Solana private key is unavailable for this account.');
    }
    final seed = await NativeCrypto.mnemonicToSeed(mnemonic);
    return NativeCrypto.deriveSolanaPrivateKeyFromSeed(
      seed,
      account.derivationIndex ?? 0,
    );
  }

  Future<String> _tronPrivateKeyForAccount(
    WalletAccount account,
    String familyAddress,
  ) async {
    final imported = await _storage.getLegacyFamilyPrivateKey(
      ChainFamily.tron,
      familyAddress,
    );
    if (imported != null && imported.isNotEmpty) return imported;
    final mnemonic = await getMnemonic(account.address);
    if (mnemonic == null || mnemonic.isEmpty) {
      throw Exception('Tron private key is unavailable for this account.');
    }
    final seed = await NativeCrypto.mnemonicToSeed(mnemonic);
    return NativeCrypto.deriveTronPrivateKeyFromSeed(
      seed,
      account.derivationIndex ?? 0,
    );
  }

  /// Get wallet mnemonic (if available)
  Future<String?> getMnemonic([String? address]) async {
    return await _storage.getMnemonic(address);
  }

  /// Check if wallet exists
  Future<bool> hasWallet() async {
    final address = await getCurrentWalletAddress();
    return address != null && address.isNotEmpty;
  }

  /// Delete wallet (logout)
  Future<void> deleteWallet() async {
    await WalletVaultService.lockAll();
    await _storage.deleteWallet();
  }

  /// Fully reset local wallet state, including passcode, wallet lists, cached
  /// token visibility, backend sessions, and all stored key material.
  Future<void> resetAppData() async {
    await WalletVaultService.lockAll();
    await _storage.clearAll();
  }

  /// Get wallet name
  Future<String?> getWalletName() async {
    return await _storage.getWalletName();
  }

  Future<List<WalletAccount>> getWalletAccounts() {
    return _storage.getWalletAccounts();
  }

  Future<WalletAccount?> getActiveWalletAccount() async {
    final address = await _storage.getWalletAddress();
    if (address == null || address.isEmpty) {
      return null;
    }
    return getWalletAccountForAddress(address);
  }

  Future<WalletAccount?> getWalletAccountForAddress(String address) async {
    final normalizedAddress = address.toLowerCase();
    final accounts = await _storage.getWalletAccounts();
    for (final account in accounts) {
      if (account.address.toLowerCase() == normalizedAddress) {
        return account;
      }
    }
    return null;
  }

  Future<void> setActiveWallet(String address) async {
    await WalletVaultService.invalidateOpenAccounts();
    await _storage.setActiveWallet(address);
    unawaited(ensureActiveStellar(address));
  }

  Future<void> removeWalletAccount(String address) async {
    await WalletVaultService.invalidateOpenAccounts();
    // Perform storage removal first.
    // This will handle active wallet replacement internally in StorageService.
    await _storage.removeWalletAccount(address);
    unawaited(ensureActiveStellar());

    // We don't need to manually setActiveWallet here anymore because
    // StorageService.removeWalletAccount handles the active wallet swap
    // if the removed account was the active one.
  }

  Future<Map<String, String>> createAdditionalWallet({
    String? walletName,
    String? seedGroupId,
    int? restoreIndex,
  }) => StorageService.withWalletLock(
    () => _createAdditionalWallet(
      walletName: walletName,
      seedGroupId: seedGroupId,
      restoreIndex: restoreIndex,
    ),
  );

  Future<Map<String, String>> _createAdditionalWallet({
    String? walletName,
    String? seedGroupId,
    int? restoreIndex,
  }) async {
    final targetSeedGroupId = await _resolveSeedGroupId(seedGroupId);
    if (targetSeedGroupId == null) {
      throw Exception(
        'Seed phrase not available. Import or create a seed phrase wallet first.',
      );
    }

    final mnemonic = await _mnemonicForSeedGroup(targetSeedGroupId);
    if (mnemonic == null || mnemonic.isEmpty) {
      throw Exception(
        'Original seed phrase not available. Unable to derive new wallet.',
      );
    }
    if (restoreIndex != null &&
        !await _storage.discoveryExclusions.contains(
          targetSeedGroupId,
          restoreIndex,
        )) {
      throw StateError('Account is not excluded');
    }
    final index =
        restoreIndex ??
        await _storage.nextManualDerivationIndex(targetSeedGroupId);
    return await _createWalletFromMnemonicLocked(
      mnemonic,
      walletName: walletName ?? 'Wallet ${index + 1}',
      derivationIndex: index,
      seedGroupId: targetSeedGroupId,
    );
  }

  Future<String?> _resolveSeedGroupId(String? seedGroupId) async {
    final provided = seedGroupId?.trim();
    if (provided != null && provided.isNotEmpty) return provided;

    final active = await getActiveWalletAccount();
    final activeGroup = active?.seedGroupId?.trim();
    if (activeGroup != null && activeGroup.isNotEmpty) return activeGroup;

    final accounts = await getWalletAccounts();
    for (final account in accounts) {
      final group = account.seedGroupId?.trim();
      if (account.origin == WalletOrigin.derived &&
          group != null &&
          group.isNotEmpty) {
        return group;
      }
    }
    return null;
  }

  /// Sign a message with the active wallet.
  Future<String> signMessage(String message) {
    return signMessageForAddress(null, message);
  }

  /// Sign a message with a specific wallet when available (Rust FFI).
  Future<String> signMessageForAddress(String? address, String message) async {
    final account = await _evmSigningAccountForAddress(address);
    try {
      final signature = await account.signPersonalMessage(message);
      return signature.startsWith('0x') ? signature.substring(2) : signature;
    } finally {
      await account.close();
    }
  }

  /// Sign EIP-712 typed data with the active wallet.
  Future<String> signTypedData(String jsonData) {
    return signTypedDataForAddress(null, jsonData);
  }

  Future<String> signTypedDataForAddress(
    String? address,
    String jsonData,
  ) async {
    final resolved = address ?? await getCurrentWalletAddress();
    if (resolved == null || resolved.isEmpty) {
      throw Exception('No wallet found');
    }
    if (!resolved.startsWith('0x')) {
      return _withFamilySigner(
        ChainFamily.tron,
        resolved,
        (signer) => signer.signTypedData(jsonData: jsonData),
      );
    }
    final account = await _evmSigningAccountForAddress(resolved);
    try {
      return await _typedDataSigner(account: account, jsonData: jsonData);
    } finally {
      await account.close();
    }
  }

  /// Captures a verified sender for multi-step operations without exposing its
  /// raw key to callers. The protected vault is opened into Rust custody.
  Future<EvmSigningAccount> getEvmSigningAccount() =>
      _activeEvmSigningAccount();

  Web3Client _clientForRpc(String rpcUrl) {
    return _web3Clients.putIfAbsent(
      rpcUrl,
      () =>
          _web3ClientFactory?.call(rpcUrl) ??
          Web3Client(rpcUrl, _httpClientService.client),
    );
  }

  Future<EvmSigningAccount> _activeEvmSigningAccount({
    EthereumAddress? expectedSender,
  }) async {
    final fromAddress = await getCurrentWalletAddress();
    if (fromAddress == null || fromAddress.trim().isEmpty) {
      throw Exception('No wallet found');
    }
    final sender = EthereumAddress.fromHex(fromAddress);
    if (expectedSender != null && sender != expectedSender) {
      throw Exception('Transaction sender does not match the active wallet');
    }
    return _evmSigningAccountForAddress(sender.with0x);
  }

  Future<EvmSigningAccount> getEvmSigningAccountForAddress(
    String address, {
    String mismatchMessage = 'Active EVM address does not match private key',
  }) => _evmSigningAccountForAddress(address, mismatchMessage: mismatchMessage);

  Future<EvmSigningAccount> _evmSigningAccountForAddress(
    String? address, {
    String mismatchMessage = 'Active EVM address does not match private key',
  }) async {
    final resolved = address ?? await getCurrentWalletAddress();
    if (resolved == null || resolved.isEmpty) {
      throw Exception('No wallet found');
    }
    final sender = EthereumAddress.fromHex(resolved);
    try {
      final signer = await _storage.openVaultAccount(
        family: ChainFamily.evm,
        address: sender.with0x,
        loadLegacyKey: () => getPrivateKey(resolved),
      );
      return EvmTransactionService.fromVault(sender: sender, signer: signer);
    } catch (error) {
      if (error.toString().contains('Vault account address mismatch')) {
        throw Exception(mismatchMessage);
      }
      rethrow;
    }
  }

  Future<rust_vault.RustWalletSigningAccount> _openFamilySigner(
    ChainFamily family,
    String address,
  ) async {
    WalletAccount? selected;
    for (final account in await getWalletAccounts()) {
      if (account.getWalletAddressForFamily(family) == address) {
        selected = account;
        break;
      }
    }
    if (selected == null) {
      throw StateError(
        'Wallet account does not own this ${family.name} address',
      );
    }
    final account = selected;
    return _storage.openVaultAccount(
      family: family,
      address: address,
      loadLegacyKey: () async {
        if (family == ChainFamily.solana) {
          final bytes = await _solanaPrivateKeyForAccount(account, address);
          try {
            return HEX.encode(bytes);
          } finally {
            bytes.fillRange(0, bytes.length, 0);
          }
        }
        return _tronPrivateKeyForAccount(account, address);
      },
    );
  }

  Future<T> _withFamilySigner<T>(
    ChainFamily family,
    String address,
    Future<T> Function(rust_vault.RustWalletSigningAccount) action,
  ) async {
    final signer = await _openFamilySigner(family, address);
    try {
      return await action(signer);
    } finally {
      await WalletVaultService.close(signer);
    }
  }

  /// Eagerly migrates every managed family and verifies persisted signing custody.
  /// A failed account keeps its legacy material and propagates the failure.
  Future<void> migrateWalletVaults() async {
    var failures = 0;
    for (final account in await getWalletAccounts()) {
      for (final family in ChainFamily.values) {
        final address = account.getWalletAddressForFamily(family);
        if (address == null) continue;
        try {
          if (family == ChainFamily.evm) {
            final signer = await getEvmSigningAccountForAddress(address);
            await signer.close();
          } else {
            final signer = await _openFamilySigner(family, address);
            await WalletVaultService.close(signer);
          }
        } catch (_) {
          failures++;
        }
      }
    }
    if (failures != 0) {
      throw StateError('Could not verify $failures wallet account vaults');
    }
  }

  /// Send native coin (ETH/BNB/MATIC/etc.) to an address
  /// Returns the transaction hash if successful
  Future<String> sendNativeTransaction({
    required String toAddress,
    required BigInt amountInBaseUnits,
    required String rpcUrl,
    required int chainId,
    BigInt? gasPriceWei,
    int? gasLimit,
    EvmFeeQuote? feeQuote,
  }) async {
    if ((gasPriceWei == null) != (gasLimit == null) ||
        feeQuote != null && (gasPriceWei != null || gasLimit != null)) {
      throw ArgumentError(
        'gasPriceWei and gasLimit must either both be supplied or both omitted',
      );
    }

    final account = await _activeEvmSigningAccount();
    try {
      final client = _clientForRpc(rpcUrl);
      final recipient = EthereumAddress.fromHex(toAddress);

      return await _broadcastQuotedEvmTransfer(
        client: client,
        account: account,
        chainId: chainId,
        to: recipient,
        valueWei: amountInBaseUnits,
        data: Uint8List(0),
        feeQuote: feeQuote,
        gasPriceWei: gasPriceWei,
        gasLimit: gasLimit,
      );
    } finally {
      await account.close();
    }
  }

  Future<String> sendTokenTransaction({
    required String tokenAddress,
    required String toAddress,
    required BigInt amountInBaseUnits,
    required String rpcUrl,
    required int chainId,
    BigInt? gasPriceWei,
    int? gasLimit,
    EvmFeeQuote? feeQuote,
  }) async {
    if ((gasPriceWei == null) != (gasLimit == null) ||
        feeQuote != null && (gasPriceWei != null || gasLimit != null)) {
      throw ArgumentError(
        'gasPriceWei and gasLimit must either both be supplied or both omitted',
      );
    }

    final account = await _activeEvmSigningAccount();
    try {
      final client = _clientForRpc(rpcUrl);
      final tokenContractAddress = EthereumAddress.fromHex(tokenAddress);
      final recipient = EthereumAddress.fromHex(toAddress);
      final data = await NativeCrypto.encodeErc20Transfer(
        toAddress: recipient.with0x,
        amount: amountInBaseUnits,
      );

      return await _broadcastQuotedEvmTransfer(
        client: client,
        account: account,
        chainId: chainId,
        to: tokenContractAddress,
        valueWei: BigInt.zero,
        gasPriceWei: gasPriceWei,
        gasLimit: gasLimit,
        feeQuote: feeQuote,
        data: data,
      );
    } finally {
      await account.close();
    }
  }

  EvmOutboundStore get evmOutbound => _storage.evmOutbound;
  EvmReplacementService evmReplacements(String rpcUrl) => EvmReplacementService(
    journal: evmOutbound,
    client: _clientForRpc(rpcUrl),
    currentSender: getCurrentWalletAddress,
    openSigner: getEvmSigningAccount,
  );

  EvmFeeService _feeService(Web3Client client) => EvmFeeService(
    rpcScope: client,
    rpc: (method, params) => client.makeRPCCall<Object?>(method, params),
  );

  Future<String> _broadcastQuotedEvmTransfer({
    required Web3Client client,
    required EvmSigningAccount account,
    required int chainId,
    required EthereumAddress to,
    required BigInt valueWei,
    required Uint8List data,
    EvmFeeQuote? feeQuote,
    BigInt? gasPriceWei,
    int? gasLimit,
  }) async {
    final intent = EvmFeeIntent(
      chainId: chainId,
      sender: account.address.with0x,
      destination: to.with0x,
      valueWei: valueWei,
      data: data,
      rpcScope: client,
    );
    final quote =
        feeQuote ??
        (gasPriceWei != null
            ? EvmFeeQuote(
                intent: intent,
                tier: EvmFeeTier.normal,
                type: EvmTransactionType.legacy,
                gasLimit: gasLimit!,
                gasPriceWei: gasPriceWei,
                quotedAt: DateTime.now(),
              )
            : (await _feeService(client).quote(
                chainId: chainId,
                sender: account.address.with0x,
                destination: to.with0x,
                valueWei: valueWei,
                data: data,
              )).forTier(EvmFeeTier.normal));
    if (!quote.intent.matches(
      chainId: chainId,
      sender: account.address.with0x,
      destination: to.with0x,
      valueWei: valueWei,
      data: data,
      rpcScope: client,
    )) {
      throw const EvmFeeQuoteException(
        'Transaction does not match the approved fee quote',
      );
    }
    quote.requireFresh(DateTime.now());
    final journal = _storage.evmOutbound;
    await journal.activate(account.address.with0x);
    EvmOutboundReservation? reservation;
    var abortedLocally = false;
    try {
      final hash = await EvmTransactionService.broadcastTransaction(
        client: client,
        account: account,
        chainId: chainId,
        to: to,
        valueWei: valueWei,
        data: data,
        gasLimit: quote.gasLimit,
        gasPriceWei: quote.gasPriceWei,
        maxFeePerGasWei: quote.maxFeePerGasWei,
        maxPriorityFeePerGasWei: quote.maxPriorityFeePerGasWei,
        broadcastTimeout: const Duration(seconds: 20),
        beforeProviderSend: () => journal.beginProviderSend(reservation!),
        validateBeforeSigning: () => quote.requireFresh(DateTime.now()),
        beforeBroadcast: (signed) async {
          final current = await getCurrentWalletAddress();
          if (current?.toLowerCase() != account.address.with0x.toLowerCase()) {
            throw const EvmReplacementException('Wallet context changed');
          }
          final confirmedNonce = await client
              .getTransactionCount(
                account.address,
                atBlock: const BlockNum.current(),
              )
              .timeout(const Duration(seconds: 12));
          quote.requireFresh(DateTime.now());
          reservation = await journal.reserve(
            EvmOutboundTransaction(
              fields: signed.fields,
              hash: signed.hash,
              state: EvmOutboundState.unknown,
              createdAt: DateTime.now(),
            ),
            confirmedNonce: confirmedNonce,
          );
          if ((await getCurrentWalletAddress())?.toLowerCase() !=
              account.address.with0x.toLowerCase()) {
            throw const EvmReplacementException('Wallet context changed');
          }
        },
        abortedBeforeBroadcast: () async {
          abortedLocally = true;
          if (reservation != null) {
            await journal.rejectedBeforeProvider(reservation!);
          }
        },
      );
      await journal.submitted(reservation!, hash);
      return hash;
    } catch (_) {
      if (reservation != null && !abortedLocally) {
        throw EvmSubmissionUnknown(reservation!.transaction.hash);
      }
      rethrow;
    }
  }

  Future<EvmFeeQuotes> quoteTransferFees({
    required int chainId,
    required String fromAddress,
    required String toAddress,
    required BigInt amountInBaseUnits,
    required String rpcUrl,
    String? tokenAddress,
  }) async {
    final client = _clientForRpc(rpcUrl);
    final sender = EthereumAddress.fromHex(fromAddress);
    final recipient = EthereumAddress.fromHex(toAddress);
    final native = tokenAddress == null || tokenAddress.isEmpty;
    final data = native
        ? Uint8List(0)
        : await NativeCrypto.encodeErc20Transfer(
            toAddress: recipient.with0x,
            amount: amountInBaseUnits,
          );
    return _feeService(client).quote(
      chainId: chainId,
      sender: sender.with0x,
      destination: native
          ? recipient.with0x
          : EthereumAddress.fromHex(tokenAddress).with0x,
      valueWei: native ? amountInBaseUnits : BigInt.zero,
      data: data,
    );
  }

  Future<String> sendNftTransaction({
    required String contractAddress,
    required String fromAddress,
    required String toAddress,
    required BigInt tokenId,
    required String tokenType,
    required BigInt amount,
    required String rpcUrl,
    required int chainId,
  }) async {
    if (contractAddress.trim().isEmpty) {
      throw Exception('NFT contract address is missing');
    }
    if (tokenId < BigInt.zero) {
      throw Exception('NFT token ID is invalid');
    }
    if (amount <= BigInt.zero) {
      throw Exception('NFT transfer amount must be greater than zero');
    }

    final sender = EthereumAddress.fromHex(fromAddress);
    final account = await _activeEvmSigningAccount(expectedSender: sender);
    try {
      final contractAddressHex = EthereumAddress.fromHex(contractAddress);
      final recipient = EthereumAddress.fromHex(toAddress);
      final isErc1155 = tokenType.toUpperCase().contains('1155');
      final data = await NativeCrypto.encodeNftTransfer(
        fromAddress: sender.with0x,
        toAddress: recipient.with0x,
        tokenId: tokenId,
        amount: amount,
        isErc1155: isErc1155,
      );
      final client = _clientForRpc(rpcUrl);
      final gasPrice = await client.getGasPrice();
      final estimatedGas = await client.estimateGas(
        sender: sender,
        to: contractAddressHex,
        data: data,
      );
      final bufferedGas = BigInt.from((estimatedGas.toInt() * 1.15).ceil());

      return await EvmTransactionService.broadcastLegacy(
        client: client,
        account: account,
        chainId: chainId,
        to: contractAddressHex,
        valueWei: BigInt.zero,
        gasPriceWei: gasPrice.getInWei,
        gasLimit: bufferedGas.toInt(),
        data: data,
      );
    } finally {
      await account.close();
    }
  }

  Future<String> sendRawTransactionRequest({
    required String rpcUrl,
    required int chainId,
    String? expectedFromAddress,
    String? toAddress,
    BigInt? valueInWei,
    String? dataHex,
    BigInt? gasPriceWei,
    BigInt? maxFeePerGasWei,
    BigInt? maxPriorityFeePerGasWei,
    int? gasLimit,
    int? nonce,
    Future<void> Function(EvmSignedTransaction transaction)? beforeBroadcast,
    Future<void> Function()? abortedBeforeBroadcast,
    void Function()? validateBeforeSigning,
  }) async {
    final typed = maxFeePerGasWei != null || maxPriorityFeePerGasWei != null;
    if (typed && gasPriceWei != null) {
      throw ArgumentError('Legacy and EIP-1559 fees must not be mixed');
    }
    final account = await _activeEvmSigningAccount();
    try {
      if (expectedFromAddress != null &&
          account.address.with0x.toLowerCase() !=
              expectedFromAddress.toLowerCase()) {
        throw StateError('The selected wallet changed before signing.');
      }
      final client = _clientForRpc(rpcUrl);
      final data = _decodeHexBytes(dataHex);
      final to = toAddress == null || toAddress.isEmpty
          ? null
          : EthereumAddress.fromHex(toAddress);
      final resolvedGasPrice = typed
          ? null
          : gasPriceWei ?? (await client.getGasPrice()).getInWei;
      final priority = typed
          ? maxPriorityFeePerGasWei ?? BigInt.from(1000000000)
          : null;
      BigInt? maxFee = maxFeePerGasWei;
      if (typed && maxFee == null) {
        final block = await client.getBlockInformation();
        final baseFee = block.baseFeePerGas;
        if (baseFee == null) {
          throw Exception('RPC did not provide an EIP-1559 base fee');
        }
        maxFee = baseFee.getInWei * BigInt.two + priority!;
      }
      final resolvedNonce =
          nonce ??
          await client.getTransactionCount(
            account.address,
            atBlock: const BlockNum.pending(),
          );
      final resolvedGasLimit =
          gasLimit ??
          (await client.estimateGas(
            sender: account.address,
            to: to,
            value: valueInWei == null ? null : EtherAmount.inWei(valueInWei),
            data: data,
            gasPrice: resolvedGasPrice == null
                ? null
                : EtherAmount.inWei(resolvedGasPrice),
            maxFeePerGas: maxFee == null ? null : EtherAmount.inWei(maxFee),
            maxPriorityFeePerGas: priority == null
                ? null
                : EtherAmount.inWei(priority),
          )).toInt();
      return await EvmTransactionService.broadcastTransaction(
        client: client,
        account: account,
        chainId: chainId,
        to: to,
        valueWei: valueInWei ?? BigInt.zero,
        gasLimit: resolvedGasLimit,
        data: data,
        nonce: resolvedNonce,
        gasPriceWei: resolvedGasPrice,
        maxFeePerGasWei: maxFee,
        maxPriorityFeePerGasWei: priority,
        beforeBroadcast: beforeBroadcast,
        abortedBeforeBroadcast: abortedBeforeBroadcast,
        validateBeforeSigning: validateBeforeSigning,
      );
    } finally {
      await account.close();
    }
  }

  Future<Map<String, dynamic>> estimateTransferFee({
    required String fromAddress,
    required String toAddress,
    required BigInt amountInBaseUnits,
    required String rpcUrl,
    String? tokenAddress,
    double nativePriceUsd = 0,
    int? chainId,
  }) async {
    final client = _clientForRpc(rpcUrl);
    final quotes = await quoteTransferFees(
      chainId: chainId ?? (await client.getChainId()).toInt(),
      fromAddress: fromAddress,
      toAddress: toAddress,
      amountInBaseUnits: amountInBaseUnits,
      rpcUrl: rpcUrl,
      tokenAddress: tokenAddress,
    );
    final quote = quotes.forTier(EvmFeeTier.normal);
    final totalFeeWei = quote.maximumTotalFeeWei;
    final totalFeeNativeDouble = EtherAmount.inWei(
      totalFeeWei,
    ).getValueInUnit(EtherUnit.ether).toDouble();

    return {
      'gasGwei': EtherAmount.inWei(
        quote.effectivePriceWei,
      ).getValueInUnit(EtherUnit.gwei),
      'gasPriceWei': quote.gasPriceWei,
      'gasLimitUnits': quote.gasLimit,
      'totalFeeEth': totalFeeNativeDouble,
      'totalFeeUsd': totalFeeNativeDouble * nativePriceUsd,
      'totalFeeWei': totalFeeWei,
      'feeQuote': quote,
      'feeQuotes': quotes,
    };
  }

  Future<Map<String, dynamic>> estimateNftTransferFee({
    required String fromAddress,
    required String toAddress,
    required String contractAddress,
    required BigInt tokenId,
    required String tokenType,
    required BigInt amount,
    required String rpcUrl,
    double nativePriceUsd = 0,
  }) async {
    final client = _clientForRpc(rpcUrl);
    final sender = EthereumAddress.fromHex(fromAddress);
    final recipient = EthereumAddress.fromHex(toAddress);
    final nftContractAddress = EthereumAddress.fromHex(contractAddress);
    final isErc1155 = tokenType.toUpperCase().contains('1155');
    final data = await NativeCrypto.encodeNftTransfer(
      fromAddress: sender.with0x,
      toAddress: recipient.with0x,
      tokenId: tokenId,
      amount: amount,
      isErc1155: isErc1155,
    );
    final gasPrice = await client.getGasPrice();
    final estimatedGas = await client.estimateGas(
      sender: sender,
      to: nftContractAddress,
      data: data,
    );
    final bufferedGas = BigInt.from((estimatedGas.toInt() * 1.15).ceil());
    final totalFeeWei = gasPrice.getInWei * bufferedGas;
    final totalFeeNativeDouble = EtherAmount.inWei(
      totalFeeWei,
    ).getValueInUnit(EtherUnit.ether).toDouble();

    return {
      'gasGwei': gasPrice.getValueInUnit(EtherUnit.gwei),
      'gasLimitUnits': bufferedGas.toDouble(),
      'totalFeeEth': totalFeeNativeDouble,
      'totalFeeUsd': totalFeeNativeDouble * nativePriceUsd,
      'totalFeeWei': totalFeeWei,
    };
  }

  Future<TransactionReceipt?> getTransactionReceipt({
    required String txHash,
    required String rpcUrl,
  }) {
    final client = _clientForRpc(rpcUrl);
    return client.getTransactionReceipt(txHash);
  }

  BigInt parseAmountToBaseUnits(String amount, {int decimals = 18}) {
    return AmountUtils.parseDecimalToBaseUnits(amount, decimals);
  }

  // ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ Solana send ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬

  /// Send SOL or an SPL token via the backend prepare-transfer ÃƒÂ¢Ã¢â‚¬Â Ã¢â‚¬â„¢ sign ÃƒÂ¢Ã¢â‚¬Â Ã¢â‚¬â„¢ broadcast pipeline.
  ///
  /// [amountLamports] is the amount in the token's smallest unit (lamports for
  /// SOL, or raw token units for SPL).  Pass [tokenMint] for SPL transfers.
  Future<String> sendSolanaTransaction({
    required String fromAddress,
    required String toAddress,
    required BigInt amountLamports,
    String? tokenMint,
  }) async {
    if (amountLamports <= BigInt.zero) {
      throw Exception('amountLamports must be greater than zero');
    }
    // Solana amounts are u64 on-chain; guard against overflow before JSON serialisation.
    final maxU64 = BigInt.parse('18446744073709551615');
    if (amountLamports > maxU64) {
      throw Exception('amountLamports exceeds maximum u64 value');
    }

    // 1. Ask the backend to build the serialized unsigned message.
    final prepareUri = AppEnvironment.blockchain(
      '/networks/solana:mainnet/prepare-transfer',
    );
    final prepareResp = await _httpClientService.client
        .post(
          prepareUri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'fromAddress': fromAddress,
            'toAddress': toAddress,
            'amountLamports': amountLamports.toString(),
            'tokenMint': tokenMint,
          }),
        )
        .timeout(const Duration(seconds: 15));

    if (prepareResp.statusCode < 200 || prepareResp.statusCode >= 300) {
      throw Exception(
        AppErrorUtils.backendMessage(
          prepareResp.body,
          fallback:
              'Solana transaction failed. Please check your balance and try again.',
        ),
      );
    }
    final prepareData = jsonDecode(prepareResp.body) as Map<String, dynamic>;

    // The backend returns the fully serialized unsigned message as base64.
    // Sign those exact bytes ÃƒÂ¢Ã¢â€šÂ¬Ã¢â‚¬Â do NOT rebuild the message locally.
    final unsignedMessageB64 = prepareData['unsignedMessage'] as String?;
    if (unsignedMessageB64 == null || unsignedMessageB64.isEmpty) {
      throw Exception('Backend did not return unsignedMessage');
    }
    final messageBytes = base64Decode(unsignedMessageB64);

    // 2. Sign the message bytes with the Ed25519 key via Rust FFI.
    //    signSolanaMessage returns a base58-encoded 64-byte signature.
    final signedBase64 = await signSolanaTransactionRaw(
      fromAddress,
      messageBytes,
    );

    // 4. Broadcast.
    final broadcastUri = AppEnvironment.blockchain(
      '/networks/solana:mainnet/broadcast',
    );
    final broadcastResp = await _httpClientService.client
        .post(
          broadcastUri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'signedTransaction': signedBase64}),
        )
        .timeout(const Duration(seconds: 15));

    if (broadcastResp.statusCode < 200 || broadcastResp.statusCode >= 300) {
      throw Exception(
        AppErrorUtils.backendMessage(
          broadcastResp.body,
          fallback:
              'Solana transaction failed. Please check your balance and try again.',
        ),
      );
    }
    final broadcastData =
        jsonDecode(broadcastResp.body) as Map<String, dynamic>;
    final txHash = broadcastData['transactionHash']?.toString();
    if (txHash == null || txHash.isEmpty) {
      throw Exception('Broadcast succeeded but no transaction hash returned');
    }
    return txHash;
  }

  // ── Solana DApp signing helpers ───────────────────────────────────────────

  /// Sign [messageBytes] with the Ed25519 key for the Solana [address].
  /// Returns the base58-encoded 64-byte signature.
  Future<String> signSolanaMessageRaw(
    String address,
    Uint8List messageBytes,
  ) async {
    return _withFamilySigner(
      ChainFamily.solana,
      address,
      (signer) => signer.signSolanaMessage(message: messageBytes),
    );
  }

  /// Compile Relay bridge instructions into a signed Solana v0 transaction
  /// (base64) using the native Rust builder. [address] is the fee payer.
  Future<String> buildAndSignSolanaBridgeTransaction({
    required String address,
    required String recentBlockhash,
    required String instructionsJson,
    required String lookupTablesJson,
  }) async {
    return _withFamilySigner(
      ChainFamily.solana,
      address,
      (signer) => signer.buildAndSignSolanaTransaction(
        recentBlockhash: recentBlockhash,
        instructionsJson: instructionsJson,
        lookupTablesJson: lookupTablesJson,
      ),
    );
  }

  /// Sign an unsigned Solana transaction (Jupiter wire format, base64).
  Future<String> signSerializedSolanaTransaction(
    String address,
    String unsignedTxBase64,
  ) async {
    return _withFamilySigner(
      ChainFamily.solana,
      address,
      (signer) => signer.signSerializedSolanaTransaction(
        transactionBase64: unsignedTxBase64,
      ),
    );
  }

  /// Sign [messageBytes] and return the fully-serialised signed Solana
  /// transaction as a base64 string: [1, <64-byte sig>, <message bytes>].
  Future<String> signSolanaTransactionRaw(
    String address,
    Uint8List messageBytes,
  ) async {
    return _withFamilySigner(
      ChainFamily.solana,
      address,
      (signer) => signer.signSolanaTransactionMessage(message: messageBytes),
    );
  }

  /// Sign and broadcast a pre-built Solana transaction message.
  /// [messageBytes] must be the raw serialised unsigned transaction message.
  /// Returns the transaction hash on success.
  Future<String> signAndBroadcastSolanaTransactionRaw(
    String address,
    Uint8List messageBytes, {
    String? family,
  }) async {
    final signedBase64 = await signSolanaTransactionRaw(address, messageBytes);
    return broadcastSignedSolanaTransactionRaw(
      signedBase64,
      walletAddress: address,
      family: family,
    );
  }

  /// Broadcast a fully serialized and signed Solana transaction.
  Future<String> broadcastSignedSolanaTransactionRaw(
    String signedBase64, {
    String? walletAddress,
    String? family,
  }) async {
    if (signedBase64.trim().isEmpty) {
      throw ArgumentError.value(
        signedBase64,
        'signedBase64',
        'Signed transaction must not be empty',
      );
    }
    final broadcastUri = AppEnvironment.blockchain(
      '/networks/solana:mainnet/broadcast',
    );
    final broadcastResp = await _httpClientService.client
        .post(
          broadcastUri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'signedTransaction': signedBase64,
            if (walletAddress != null && walletAddress.trim().isNotEmpty)
              'walletAddress': walletAddress,
            if (family != null && family.trim().isNotEmpty) 'family': family,
          }),
        )
        .timeout(const Duration(seconds: 30));
    if (broadcastResp.statusCode < 200 || broadcastResp.statusCode >= 300) {
      throw Exception(
        AppErrorUtils.backendMessage(
          broadcastResp.body,
          fallback:
              'Solana transaction failed. Please check your balance and try again.',
        ),
      );
    }
    final broadcastData =
        jsonDecode(broadcastResp.body) as Map<String, dynamic>;
    final txHash = broadcastData['transactionHash']?.toString();
    if (txHash == null || txHash.isEmpty) {
      throw Exception('Broadcast succeeded but no transaction hash returned');
    }
    return txHash;
  }

  /// Fetches the current Bubblegum Merkle proof, signs the prepared Solana
  /// message locally, and broadcasts the compressed NFT transfer.
  Future<String> sendCompressedNft({
    required String assetId,
    required String fromAddress,
    required String toAddress,
  }) async {
    final prepareUri = AppEnvironment.blockchain(
      '/networks/solana:mainnet/prepare-cnft-transfer',
    );
    final response = await _httpClientService.client
        .post(
          prepareUri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'assetId': assetId,
            'fromAddress': fromAddress,
            'toAddress': toAddress,
          }),
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        AppErrorUtils.backendMessage(
          response.body,
          fallback:
              'The compressed NFT transfer proof could not be prepared. Please try again.',
        ),
      );
    }
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final unsignedMessage = data['unsignedMessage']?.toString();
    if (unsignedMessage == null || unsignedMessage.isEmpty) {
      throw Exception('The compressed NFT transfer message is missing.');
    }
    return signAndBroadcastSolanaTransactionRaw(
      fromAddress,
      Uint8List.fromList(base64Decode(unsignedMessage)),
      family: 'nft',
    );
  }

  // ── Tron DApp signing helpers ─────────────────────────────────────────────

  /// Sign a Tron transaction JSON object with the key for [address].
  /// [unsignedTx] must contain a `raw_data_hex` field.
  /// Returns the transaction map with a `signature` list appended.
  Future<Map<String, dynamic>> signTronTransactionRaw(
    String address,
    Map<String, dynamic> unsignedTx,
  ) async {
    final rawDataHex = (unsignedTx['raw_data_hex'] ?? unsignedTx['rawDataHex'])
        ?.toString();
    if (rawDataHex == null || rawDataHex.isEmpty) {
      throw Exception('signTronTransactionRaw: missing raw_data_hex');
    }
    final signature = await _withFamilySigner(
      ChainFamily.tron,
      address,
      (signer) => signer.signTronTransaction(rawDataHex: rawDataHex),
    );
    final signatureHex = signature.startsWith('0x')
        ? signature.substring(2)
        : signature;
    return {
      ...unsignedTx,
      'signature': [signatureHex],
    };
  }

  /// Sign a UTF-8 message using TRON's personal-message prefix.
  /// Returns a 0x-prefixed recoverable signature.
  Future<String> signTronMessageRaw(String address, String message) async {
    return _withFamilySigner(
      ChainFamily.tron,
      address,
      (signer) => signer.signTronMessage(message: message),
    );
  }

  /// Encode raw bytes as a base58 string.
  static String encodeBase58Bytes(Uint8List bytes) {
    const alphabet =
        '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';

    int leadingZeros = 0;
    for (final byte in bytes) {
      if (byte == 0) {
        leadingZeros++;
      } else {
        break;
      }
    }

    final digits = List<int>.filled((bytes.length * 138 ~/ 100) + 1, 0);
    int digitLen = 0;
    for (final byte in bytes) {
      int carry = byte;
      for (int i = 0; i < digitLen; i++) {
        carry += digits[i] << 8;
        digits[i] = carry % 58;
        carry ~/= 58;
      }
      while (carry > 0) {
        digits[digitLen++] = carry % 58;
        carry ~/= 58;
      }
    }

    final result = StringBuffer();
    for (int i = 0; i < leadingZeros; i++) {
      result.write('1');
    }
    for (int i = digitLen - 1; i >= 0; i--) {
      result.write(alphabet[digits[i]]);
    }
    return result.toString();
  }

  /// Decode any base58-encoded byte sequence to raw bytes.
  /// Uses an O(n) lookup-table approach instead of BigInt arithmetic.
  static Uint8List decodeBase58Bytes(String input) {
    // Lookup table: ASCII code ÃƒÂ¢Ã¢â‚¬Â Ã¢â‚¬â„¢ base58 digit value, -1 for invalid chars.
    const int invalidDigit = -1;
    const List<int> base58Table = [
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit, // 0-7
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit, // 8-15
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit, // 16-23
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit, // 24-31
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit, // 32-39
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit, // 40-47
      invalidDigit, 0, 1, 2, 3, 4, 5, 6, // 48-55  '1'-'7'
      7,
      8,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit, // 56-63  '8','9'
      invalidDigit, 9, 10, 11, 12, 13, 14, 15, // 64-71  'A'-'G'
      16,
      invalidDigit,
      17,
      18,
      19,
      20,
      21,
      invalidDigit, // 72-79  'H'-'O' (no 'I','O')
      22, 23, 24, 25, 26, 27, 28, 29, // 80-87  'P'-'W'
      30,
      31,
      32,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit, // 88-96  'X','Y','Z','['...
      invalidDigit, 33, 34, 35, 36, 37, 38, 39, // 96-103 'a'-'g'
      40, 41, 42, 43, invalidDigit, 44, 45, 46, // 104-111 'h'-'o' (no 'l')
      47, 48, 49, 50, 51, 52, 53, 54, // 112-119 'p'-'w'
      55,
      56,
      57,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit,
      invalidDigit, // 120-127 'x','y','z'
    ];

    // Count leading '1' chars (each maps to a leading 0x00 byte).
    int leadingZeros = 0;
    for (final ch in input.codeUnits) {
      if (ch == 49) {
        // '1'
        leadingZeros++;
      } else {
        break;
      }
    }

    // Decode into a byte array using base-58 long division.
    // Output size upper bound: ceil(inputLen * log(58) / log(256)) ÃƒÂ¢Ã¢â‚¬Â°Ã‹â€  inputLen * 0.733
    final output = List<int>.filled(input.length, 0);
    int outputLen = 0;

    for (final ch in input.codeUnits) {
      if (ch >= base58Table.length) {
        throw FormatException('Invalid base58 character: $ch');
      }
      int carry = base58Table[ch];
      if (carry == invalidDigit) {
        throw FormatException('Invalid base58 character: $ch');
      }
      for (int i = 0; i < outputLen; i++) {
        carry += output[i] * 58;
        output[i] = carry & 0xff;
        carry >>= 8;
      }
      while (carry > 0) {
        output[outputLen++] = carry & 0xff;
        carry >>= 8;
      }
    }

    // output is little-endian; reverse to big-endian and prepend leading zeros.
    final result = Uint8List(leadingZeros + outputLen);
    for (int i = 0; i < outputLen; i++) {
      result[leadingZeros + i] = output[outputLen - 1 - i];
    }

    return result;
  }

  /// Decode a base58-encoded Ed25519 signature (64 bytes) to raw bytes.
  static Uint8List decodeBase58Signature(String input) {
    final result = decodeBase58Bytes(input);
    if (result.length != 64) {
      throw FormatException(
        'Expected 64-byte Ed25519 signature, got ${result.length} bytes',
      );
    }
    return result;
  }

  // ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ Tron send ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬ÃƒÂ¢Ã¢â‚¬ÂÃ¢â€šÂ¬

  /// Send TRX or a TRC-20 token via the backend prepare-transfer ÃƒÂ¢Ã¢â‚¬Â Ã¢â‚¬â„¢ sign ÃƒÂ¢Ã¢â‚¬Â Ã¢â‚¬â„¢ broadcast pipeline.
  ///
  /// [amount] is in SUN for TRX, or the token's smallest unit for TRC-20.
  Future<String> sendTronTransaction({
    required String fromAddress,
    required String toAddress,
    required BigInt amount,
    String? tokenContract,
    String networkKey = 'tron:mainnet',
  }) async {
    if (amount <= BigInt.zero) {
      throw Exception('amount must be greater than zero');
    }

    // 1. Prepare the unsigned transaction via the backend.
    final prepareUri = AppEnvironment.blockchain(
      '/networks/${Uri.encodeComponent(networkKey)}/prepare-transfer',
    );
    final prepareResp = await _httpClientService.client
        .post(
          prepareUri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'fromAddress': fromAddress,
            'toAddress': toAddress,
            'amount': amount.toString(),
            'tokenContract': tokenContract,
          }),
        )
        .timeout(const Duration(seconds: 15));

    if (prepareResp.statusCode < 200 || prepareResp.statusCode >= 300) {
      throw Exception(
        AppErrorUtils.backendMessage(
          prepareResp.body,
          fallback:
              'Tron transaction failed. Please check your balance and try again.',
        ),
      );
    }
    final prepareData = jsonDecode(prepareResp.body) as Map<String, dynamic>;
    final unsignedTx = prepareData['unsignedTransaction'];
    if (unsignedTx == null) {
      throw Exception('Backend did not return unsignedTransaction');
    }

    // 2. Tron signs SHA-256(raw_data_hex bytes), not the raw bytes directly.
    //    raw_data_hex is the hex-encoded serialized transaction body.
    final rawDataHex = (unsignedTx['raw_data_hex'] ?? unsignedTx['rawDataHex'])
        ?.toString();
    if (rawDataHex == null || rawDataHex.isEmpty) {
      throw Exception('unsignedTransaction missing raw_data_hex');
    }
    final signature = await _withFamilySigner(
      ChainFamily.tron,
      fromAddress,
      (signer) => signer.signTronTransaction(rawDataHex: rawDataHex),
    );
    final signatureHex = signature.startsWith('0x')
        ? signature.substring(2)
        : signature;

    // 3. Attach signature and broadcast.
    final signedTx = Map<String, dynamic>.from(unsignedTx as Map);
    signedTx['signature'] = [signatureHex];

    final broadcastUri = AppEnvironment.blockchain(
      '/networks/${Uri.encodeComponent(networkKey)}/broadcast',
    );
    final broadcastResp = await _httpClientService.client
        .post(
          broadcastUri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'signedTransactionJson': signedTx}),
        )
        .timeout(const Duration(seconds: 15));

    if (broadcastResp.statusCode < 200 || broadcastResp.statusCode >= 300) {
      throw Exception(
        AppErrorUtils.backendMessage(
          broadcastResp.body,
          fallback:
              'Tron transaction failed. Please check your balance and try again.',
        ),
      );
    }
    final broadcastData =
        jsonDecode(broadcastResp.body) as Map<String, dynamic>;
    final txHash = broadcastData['transactionHash']?.toString();
    if (txHash == null || txHash.isEmpty) {
      throw Exception('Broadcast succeeded but no transaction hash returned');
    }
    return txHash;
  }

  Uint8List? _decodeHexBytes(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty || trimmed == '0x') {
      return null;
    }
    final normalized = trimmed.startsWith('0x')
        ? trimmed.substring(2)
        : trimmed;
    if (normalized.isEmpty) {
      return null;
    }
    if (normalized.length.isOdd) {
      throw const FormatException(
        'Invalid transaction data hex: expected an even number of characters.',
      );
    }
    if (!RegExp(r'^[0-9a-fA-F]+$').hasMatch(normalized)) {
      throw const FormatException(
        'Invalid transaction data hex: contains non-hex characters.',
      );
    }
    return Uint8List.fromList(HEX.decode(normalized));
  }
}

class _DerivedWalletMaterial {
  const _DerivedWalletMaterial({
    required this.derivationIndex,
    required this.privateKey,
    required this.evmAddress,
    required this.solanaAddress,
    required this.tronAddress,
    required this.publicKey,
  });

  final int derivationIndex;
  final String privateKey;
  final String evmAddress;
  final String solanaAddress;
  final String tronAddress;
  final String publicKey;

  Map<String, String> toResult() => {
    'address': evmAddress,
    'evmAddress': evmAddress,
    'solanaAddress': solanaAddress,
    'tronAddress': tronAddress,
    'privateKey': privateKey,
    'publicKey': publicKey,
    'derivationIndex': derivationIndex.toString(),
  };
}
