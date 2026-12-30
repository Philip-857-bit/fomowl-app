import 'dart:convert';
import 'dart:async';
import 'dart:math';

import 'package:pointycastle/key_derivators/api.dart' as dart_argon2;
import 'package:pointycastle/key_derivators/argon2.dart' as dart_argon2;
import 'package:shared_preferences/shared_preferences.dart';
import '../src/rust/api/argon2.dart' as rust_argon2;
import 'package:flutter/foundation.dart';

import '../models/chain.dart';
import '../models/wallet_account.dart';
import '../utils/language_utils.dart';
import 'secure_store.dart';
import 'discovery/discovery_exclusion_store.dart';
import 'stellar/account/stellar_account_store.dart';
import 'stellar/discovery/stellar_discovery_record_store.dart';
import 'bitcoin/bitcoin_account_store.dart';
import 'wallet_vault_service.dart';
import 'evm_outbound_store.dart';
import '../src/rust/api/wallet_vault.dart' as rust_vault;

/// Handles secure storage of sensitive data and preferences.
class StorageService implements WalletVaultStore {
  StorageService({
    SecureStore? secureStore,
    SharedPreferences? sharedPreferences,
  }) : _secureStore = secureStore ?? const FlutterSecureStoreAdapter(),
       _sharedPreferences = sharedPreferences;

  final SecureStore _secureStore;
  DiscoveryExclusionStore get discoveryExclusions =>
      DiscoveryExclusionStore(() => _prefs);
  StellarDiscoveryRecordStore get stellarDiscovery =>
      StellarDiscoveryRecordStore(() => _prefs);
  StellarAccountStore get stellarAccounts =>
      StellarAccountStore(_secureStore, () => _prefs);
  BitcoinAccountStore get bitcoinAccounts => BitcoinAccountStore(_secureStore);
  EvmOutboundStore get evmOutbound => EvmOutboundStore(_secureStore);
  static final Expando<WalletVaultService> _vaults = Expando();
  WalletVaultService get _vault =>
      _vaults[_secureStore] ??= WalletVaultService(this);
  final SharedPreferences? _sharedPreferences;

  static const String _keyPrivateKey = 'wallet_private_key';
  static const String _keyMnemonic = 'wallet_mnemonic';
  static const String _keyAddress = 'wallet_address';
  static const String _keyWalletName = 'wallet_name';
  static const String _keyPasscode = 'user_passcode';
  static const String _keyWalletList = 'wallet_list';
  static const String _keyNextDerivationIndex = 'next_derivation_index';
  static const String _keyCurrentDerivationIndex = 'current_derivation_index';
  static const String _legacySeedGroupId = 'seed_legacy';
  static const String _keySeedGroupNextDerivationIndexPrefix =
      'seed_group_next_derivation_index_';

  static const String _keyPendingSeedDiscoveries = 'pending_seed_discoveries';
  static const String _keyBiometricEnabled = 'biometric_enabled';
  static const String _keyFaceIdEnabled = 'face_id_enabled';
  static const String _keyFingerprintEnabled = 'fingerprint_enabled';
  static const String _keyLanguage = 'app_language';
  static const String _keyCurrency = 'preferred_currency';
  static const String _keyFirstLaunch = 'first_launch';
  static const String _keyFailedAttempts = 'failed_attempts';
  static const String _keyLockoutUntil = 'lockout_until';
  static const String _keyTwoFactorEnabled = 'two_factor_enabled';
  static const String _keyTwoFactorAuthorityWallet =
      'two_factor_authority_wallet';
  static const String _keyAutoLockMinutes = 'auto_lock_minutes';
  static const String _keyLockOnBackground = 'lock_on_background';
  static const String _keyBackendSessionPrefix = 'backend_session_';
  static const String _keyCashinProfileSessionPrefix =
      'cashin_profile_session_';
  static const String _keyNotificationDevicePrefix = 'notification_device_';
  static const String _keyPushPreferencePrefix = 'push_pref_';
  static const String _keyEnabledChainFamilies = 'enabled_chain_families';
  static const String _keyThemeMode = 'wallet_theme_mode';

  static const int maxFailedAttempts = 5;

  // 60-second lockout after maxFailedAttempts consecutive wrong passcode
  // attempts. This limits brute-force to ≤300 guesses/hour while remaining
  // tolerable for legitimate users who forget their PIN.
  static const int lockoutDurationSeconds = 60;
  static const int _passcodeHashVersion = 2;
  static const int _passcodeHashIterations = 3;
  static const int _passcodeSaltLength = 16;
  static const int _passcodeHashBytes = 32;
  static const int _passcodeMemoryPowerOf2 = 16;

  Future<SharedPreferences> get _prefs async =>
      _sharedPreferences ?? SharedPreferences.getInstance();

  Future<void> saveWallet({
    required String address,
    required String privateKey,
    String? mnemonic,
    String? walletName,
    WalletOrigin origin = WalletOrigin.derived,
    int? derivationIndex,
    String? seedGroupId,
    DateTime? createdAt,
    Map<ChainFamily, String>? addressesByFamily,
    bool makeActive = true,
  }) async {
    if (makeActive) {
      await _secureStore.write(key: _keyAddress, value: address);
      await _secureStore.write(key: _keyPrivateKey, value: privateKey);
    }
    await _secureStore.write(
      key: _walletPrivateKeyKey(address),
      value: privateKey,
    );

    if (mnemonic != null) {
      final normalizedSeedGroupId = _normalizeSeedGroupId(seedGroupId);
      if (normalizedSeedGroupId != null) {
        await _secureStore.write(
          key: _seedGroupMnemonicKey(normalizedSeedGroupId),
          value: mnemonic,
        );
      }
      await _secureStore.write(
        key: _walletMnemonicKey(address),
        value: mnemonic,
      );
      // Keep global key for legacy single-wallet access
      if (makeActive) {
        await _secureStore.write(key: _keyMnemonic, value: mnemonic);
      }
    }

    if (makeActive && walletName != null) {
      await _secureStore.write(key: _keyWalletName, value: walletName);
    }

    final account = WalletAccount(
      address: address,
      name: walletName ?? 'Wallet',
      origin: origin,
      derivationIndex: derivationIndex,
      seedGroupId: _normalizeSeedGroupId(seedGroupId),
      createdAt: createdAt ?? DateTime.now(),
      addressesByFamily: addressesByFamily,
    );
    await _upsertWalletAccount(account);

    if (derivationIndex != null) {
      if (makeActive) await _setCurrentDerivationIndex(derivationIndex);
      final nextIndex = await getNextDerivationIndex();
      if (derivationIndex >= nextIndex) {
        await setNextDerivationIndex(derivationIndex + 1);
      }
      final normalizedSeedGroupId = _normalizeSeedGroupId(seedGroupId);
      if (normalizedSeedGroupId != null) {
        final groupNextIndex = await getNextDerivationIndex(
          normalizedSeedGroupId,
        );
        // Only background discovery can create gaps. Explicitly removed
        // wallets must not become candidates for manual creation again.
        final prefs = await _prefs;
        final key = 'discovery_gaps_$normalizedSeedGroupId';
        final gaps = prefs.getStringList(key) ?? <String>[];
        if (!makeActive && derivationIndex > groupNextIndex) {
          for (var i = groupNextIndex; i < derivationIndex; i++) {
            gaps.add('$i');
          }
          await prefs.setStringList(key, gaps);
        } else if (gaps.remove('$derivationIndex')) {
          await prefs.setStringList(key, gaps);
        }
        if (derivationIndex >= groupNextIndex) {
          await setNextDerivationIndex(
            derivationIndex + 1,
            normalizedSeedGroupId,
          );
        }
      }
    }
  }

  Future<int> nextManualDerivationIndex(String group) async {
    final gaps = (await _prefs).getStringList('discovery_gaps_$group');
    if (gaps != null && gaps.isNotEmpty) {
      final excluded = await discoveryExclusions.read(group);
      for (final gap in gaps.map(int.parse)) {
        if (!excluded.contains(gap)) return gap;
      }
    }
    return getNextDerivationIndex(group);
  }

  Future<String?> getWalletAddress() => _secureStore.read(key: _keyAddress);

  /// Unfinished seed account searches, keyed by seed group. Stores scan progress and a run ID.
  Future<Map<String, dynamic>> getPendingSeedDiscoveries() async {
    final raw = (await _prefs).getString(_keyPendingSeedDiscoveries);
    return raw == null ? {} : jsonDecode(raw) as Map<String, dynamic>;
  }

  Future<void> setPendingSeedDiscovery(
    String seedGroupId,
    Map<String, dynamic>? checkpoint,
  ) => withWalletLock(() => writeSeedDiscoveryLocked(seedGroupId, checkpoint));

  /// Caller holds the wallet lock across the wallet and checkpoint writes.
  Future<void> writeSeedDiscoveryLocked(
    String seedGroupId,
    Map<String, dynamic>? checkpoint,
  ) async {
    final pending = await getPendingSeedDiscoveries();
    if (checkpoint == null) {
      pending.remove(seedGroupId);
    } else {
      pending[seedGroupId] = checkpoint;
    }
    await (await _prefs).setString(
      _keyPendingSeedDiscoveries,
      jsonEncode(pending),
    );
  }

  /// Compatibility/private-key export boundary. Routine signing opens vaults.
  Future<String?> getPrivateKey() async {
    final address = await getWalletAddress();
    if (address != null) return getPrivateKeyForAddress(address);
    return _secureStore.read(key: _keyPrivateKey);
  }

  Future<String?> getPrivateKeyForAddress(String address) async {
    final family = _primaryFamily(address);
    if (await readVaultRecord(family, address) != null) {
      return _vault.exportKey(family, address);
    }
    return getLegacyPrivateKeyForAddress(address);
  }

  Future<String?> getLegacyPrivateKeyForAddress(String address) async {
    final key = await _secureStore.read(key: _walletPrivateKeyKey(address));
    if (key != null) return key;
    final active = await getWalletAddress();
    if (active != null &&
        _sameAddress(_primaryFamily(address), active, address)) {
      return _secureStore.read(key: _keyPrivateKey);
    }
    return null;
  }

  ChainFamily _primaryFamily(String address) => address.startsWith('0x')
      ? ChainFamily.evm
      : address.startsWith('T') && address.length == 34
      ? ChainFamily.tron
      : ChainFamily.solana;

  bool _sameAddress(ChainFamily family, String a, String b) =>
      family == ChainFamily.evm ? a.toLowerCase() == b.toLowerCase() : a == b;

  String _vaultKey(ChainFamily family, String address) =>
      'wallet_vault_v1_${family.name}_${family == ChainFamily.evm ? address.toLowerCase() : address}';

  @override
  Future<String?> readVaultRecord(ChainFamily family, String address) =>
      _secureStore.read(key: _vaultKey(family, address));

  @override
  Future<void> writeVaultRecord(
    ChainFamily family,
    String address,
    String value,
  ) => _secureStore.write(key: _vaultKey(family, address), value: value);

  Future<rust_vault.RustWalletSigningAccount> openVaultAccount({
    required ChainFamily family,
    required String address,
    required Future<String?> Function() loadLegacyKey,
  }) => _vault.open(
    family: family,
    address: address,
    loadLegacyKey: loadLegacyKey,
    removeVerifiedLegacyKey: () => _removeVerifiedLegacyKey(family, address),
  );

  Future<void> _removeVerifiedLegacyKey(
    ChainFamily family,
    String address,
  ) async {
    await _secureStore.delete(key: _familyPrivateKeyKey(family, address));
    await _secureStore.delete(key: _walletPrivateKeyKey(address));
    final active = await getWalletAddress();
    if (active != null && _sameAddress(family, active, address)) {
      await _secureStore.delete(key: _keyPrivateKey);
    }
  }

  Future<String> exportVaultKey(ChainFamily family, String address) =>
      _vault.exportKey(family, address);

  Future<void> _deleteAccountVaults(WalletAccount account) async {
    for (final family in ChainFamily.values) {
      final address = account.getWalletAddressForFamily(family);
      if (address == null) continue;
      if (family == ChainFamily.evm &&
          RegExp(r'^0x[0-9a-fA-F]{40}$').hasMatch(address)) {
        await evmOutbound.deleteWallet(address);
      }
      await _secureStore.delete(key: _vaultKey(family, address));
      await _secureStore.delete(key: _familyPrivateKeyKey(family, address));
    }
  }

  Future<String?> getMnemonic([String? address]) async {
    if (address != null) {
      final account = await _findWallet(address);
      final seedGroupId = _normalizeSeedGroupId(account?.seedGroupId);
      if (seedGroupId != null) {
        final grouped = await getMnemonicForSeedGroup(seedGroupId);
        if (grouped != null && grouped.isNotEmpty) return grouped;
      }
      final addressMnemonic = await _secureStore.read(
        key: _walletMnemonicKey(address),
      );
      if (addressMnemonic != null &&
          addressMnemonic.isNotEmpty &&
          seedGroupId != null) {
        await _secureStore.write(
          key: _seedGroupMnemonicKey(seedGroupId),
          value: addressMnemonic,
        );
      }
      if (addressMnemonic != null && addressMnemonic.isNotEmpty) {
        return addressMnemonic;
      }

      final legacyMnemonic = await _secureStore.read(key: _keyMnemonic);
      if (legacyMnemonic != null &&
          legacyMnemonic.isNotEmpty &&
          seedGroupId != null) {
        await _secureStore.write(
          key: _seedGroupMnemonicKey(seedGroupId),
          value: legacyMnemonic,
        );
        await _secureStore.write(
          key: _walletMnemonicKey(address),
          value: legacyMnemonic,
        );
      }
      return legacyMnemonic;
    }
    // Fallback to active address specific key
    final activeAddress = await getWalletAddress();
    if (activeAddress != null) {
      final existing = await _secureStore.read(
        key: _walletMnemonicKey(activeAddress),
      );
      if (existing != null) return existing;
    }
    // Legacy fallback
    return _secureStore.read(key: _keyMnemonic);
  }

  /// Bitcoin provisioning must not assign an unrelated legacy seed to a new seed group.
  /// The caller also verifies the derived public wallet identity before sealing custody.
  Future<String?> getMnemonicForSeedWallet(String address) async {
    final wallet = await _findWallet(address);
    if (wallet == null || wallet.origin != WalletOrigin.derived) return null;
    final group = _normalizeSeedGroupId(wallet.seedGroupId);
    if (group != null) {
      final grouped = await getMnemonicForSeedGroup(group);
      if (grouped != null && grouped.isNotEmpty) return grouped;
    }
    final specific = await _secureStore.read(
      key: _walletMnemonicKey(wallet.address),
    );
    if (specific != null && specific.isNotEmpty) return specific;
    if (group == null || group == _legacySeedGroupId) {
      return _secureStore.read(key: _keyMnemonic);
    }
    return null;
  }

  Future<String?> getMnemonicForSeedGroup(String seedGroupId) {
    return _secureStore.read(key: _seedGroupMnemonicKey(seedGroupId));
  }

  Future<String?> getWalletName() => _secureStore.read(key: _keyWalletName);

  Future<void> saveBackendSession({
    required String walletAddress,
    required String token,
    required String expiresAt,
  }) {
    return _secureStore.write(
      key: _backendSessionKey(walletAddress),
      value: jsonEncode({'token': token, 'expiresAt': expiresAt}),
    );
  }

  Future<Map<String, String>?> getBackendSession(String walletAddress) async {
    final raw = await _secureStore.read(key: _backendSessionKey(walletAddress));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final token = decoded['token']?.toString();
      final expiresAt = decoded['expiresAt']?.toString();
      if (token == null ||
          token.isEmpty ||
          expiresAt == null ||
          expiresAt.isEmpty) {
        return null;
      }
      return {'token': token, 'expiresAt': expiresAt};
    } catch (_) {
      return null;
    }
  }

  Future<void> clearBackendSession(String walletAddress) {
    return _secureStore.delete(key: _backendSessionKey(walletAddress));
  }

  String _cashinProfileSessionKey(String address) =>
      '$_keyCashinProfileSessionPrefix${address.toLowerCase()}';

  Future<void> saveCashinProfileSession({
    required String walletAddress,
    required String token,
    required String expiresAt,
  }) {
    return _secureStore.write(
      key: _cashinProfileSessionKey(walletAddress),
      value: jsonEncode({'token': token, 'expiresAt': expiresAt}),
    );
  }

  Future<Map<String, String>?> getCashinProfileSession(
    String walletAddress,
  ) async {
    final raw = await _secureStore.read(
      key: _cashinProfileSessionKey(walletAddress),
    );
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final token = decoded['token']?.toString();
      final expiresAt = decoded['expiresAt']?.toString();
      if (token == null ||
          token.isEmpty ||
          expiresAt == null ||
          expiresAt.isEmpty) {
        return null;
      }
      return {'token': token, 'expiresAt': expiresAt};
    } catch (_) {
      return null;
    }
  }

  Future<void> clearCashinProfileSession(String walletAddress) {
    return _secureStore.delete(key: _cashinProfileSessionKey(walletAddress));
  }

  Future<void> saveNotificationDeviceRegistration({
    required String walletAddress,
    required String token,
    required String appVersion,
  }) {
    return _secureStore.write(
      key: _notificationDeviceKey(walletAddress),
      value: jsonEncode({'token': token, 'appVersion': appVersion}),
    );
  }

  Future<Map<String, String>?> getNotificationDeviceRegistration(
    String walletAddress,
  ) async {
    final raw = await _secureStore.read(
      key: _notificationDeviceKey(walletAddress),
    );
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final token = decoded['token']?.toString();
      final appVersion = decoded['appVersion']?.toString();
      if (token == null || token.isEmpty) {
        return null;
      }
      return {'token': token, 'appVersion': appVersion ?? ''};
    } catch (_) {
      return null;
    }
  }

  Future<void> clearNotificationDeviceRegistration(String walletAddress) {
    return _secureStore.delete(key: _notificationDeviceKey(walletAddress));
  }

  Future<void> setPushNotificationsEnabledForWallet(
    String walletAddress,
    bool enabled,
  ) {
    return _secureStore.write(
      key: _pushPreferenceKey(walletAddress),
      value: enabled ? '1' : '0',
    );
  }

  Future<bool?> getPushNotificationsEnabledForWallet(
    String walletAddress,
  ) async {
    final raw = await _secureStore.read(key: _pushPreferenceKey(walletAddress));
    if (raw == null || raw.isEmpty) return null;
    if (raw == '1') return true;
    if (raw == '0') return false;
    return null;
  }

  Future<void> deleteWallet() => withWalletLock(_deleteWallet);

  Future<void> _deleteWallet() async {
    final address = await getWalletAddress();
    if (address != null) {
      final account = await _findWallet(address);
      if (account != null) await _deleteAccountVaults(account);
      await _secureStore.delete(key: _walletMnemonicKey(address));
      await _secureStore.delete(key: _walletPrivateKeyKey(address));
    }
    await _secureStore.delete(key: _keyAddress);
    await _secureStore.delete(key: _keyPrivateKey);
    await _secureStore.delete(key: _keyMnemonic);
    await _secureStore.delete(key: _keyWalletName);
  }

  Future<void> setActiveWallet(String? address) async {
    if (address == null) {
      await clearActiveWallet();
      return;
    }
    final wallet = await _findWallet(address);
    if (wallet == null) throw Exception('Wallet not found');
    final isStandaloneCustody =
        wallet.isStandaloneStellar || wallet.isStandaloneBitcoin;
    final family = _primaryFamily(address);
    final migrated =
        isStandaloneCustody || await readVaultRecord(family, address) != null;
    final privateKey = migrated
        ? null
        : await getLegacyPrivateKeyForAddress(address);
    if (!migrated && privateKey == null) {
      throw Exception('Missing private key for wallet');
    }
    await _secureStore.write(key: _keyAddress, value: address);
    if (migrated) {
      await _secureStore.delete(key: _keyPrivateKey);
    } else {
      await _secureStore.write(key: _keyPrivateKey, value: privateKey!);
    }
    await _secureStore.write(key: _keyWalletName, value: wallet.name);
    if (wallet.derivationIndex != null) {
      await _setCurrentDerivationIndex(wallet.derivationIndex!);
    }
  }

  Future<void> clearActiveWallet() async {
    await _secureStore.delete(key: _keyAddress);
    await _secureStore.delete(key: _keyPrivateKey);
    await _secureStore.delete(key: _keyWalletName);
  }

  Future<void> setWalletBitcoinSupport(String address, bool supported) async {
    final accounts = await getWalletAccounts();
    final index = accounts.indexWhere(
      (account) => account.address.toLowerCase() == address.toLowerCase(),
    );
    if (index < 0) throw StateError('Wallet not found');
    final account = accounts[index];
    if (supported &&
        account.origin != WalletOrigin.derived &&
        !account.isStandaloneBitcoin) {
      throw StateError('Bitcoin requires a seed or imported Bitcoin wallet');
    }
    accounts[index] = WalletAccount(
      address: account.address,
      name: account.name,
      origin: account.origin,
      derivationIndex: account.derivationIndex,
      seedGroupId: account.seedGroupId,
      createdAt: account.createdAt,
      addressesByFamily: account.addressesByFamily,
      supportsBitcoin: supported,
    );
    await _saveWalletAccounts(accounts);
  }

  Future<void> renameWallet(String address, String newName) async {
    final accounts = await getWalletAccounts();
    final index = accounts.indexWhere(
      (a) => a.address.toLowerCase() == address.toLowerCase(),
    );
    if (index < 0) return;
    final account = accounts[index];
    accounts[index] = WalletAccount(
      address: account.address,
      name: newName,
      supportsBitcoin: account.supportsBitcoin,
      origin: account.origin,
      derivationIndex: account.derivationIndex,
      seedGroupId: account.seedGroupId,
      createdAt: account.createdAt,
      addressesByFamily: account.addressesByFamily,
    );
    await _saveWalletAccounts(accounts);
    final activeAddress = await getWalletAddress();
    if (activeAddress != null &&
        activeAddress.toLowerCase() == address.toLowerCase()) {
      await _secureStore.write(key: _keyWalletName, value: newName);
    }
  }

  static Future<void>? _walletLock;

  /// Serializes wallet removal with writes that must not resurrect a wallet.
  /// Not reentrant.
  static Future<T> withWalletLock<T>(Future<T> Function() action) async {
    final previous = _walletLock;
    final done = Completer<void>();
    _walletLock = done.future;
    if (previous != null) await previous;
    try {
      return await action();
    } finally {
      done.complete();
      if (identical(_walletLock, done.future)) _walletLock = null;
    }
  }

  Future<void> removeWalletAccount(String address) =>
      withWalletLock(() => _removeWalletAccount(address));

  Future<void> _removeWalletAccount(String address) async {
    final accounts = await getWalletAccounts();
    final normalized = address.toLowerCase();
    final index = accounts.indexWhere(
      (a) => a.address.toLowerCase() == normalized,
    );
    if (index < 0) {
      throw Exception('Wallet not found');
    }
    if (accounts.length <= 1) {
      throw Exception('You must keep at least one wallet');
    }

    final authorityWallet = await getTwoFactorAuthorityWallet();
    if (authorityWallet == normalized && await isTwoFactorEnabled()) {
      throw Exception(
        'Disable authenticator 2FA before removing its security wallet',
      );
    }
    if (authorityWallet == normalized) {
      await clearTwoFactorAuthorityWallet();
    }

    await stellarAccounts.deleteWallet(
      normalized,
      knownIndex: accounts[index].derivationIndex,
    );
    await bitcoinAccounts.deleteWallet(normalized);

    final wasActive = (await getWalletAddress())?.toLowerCase() == normalized;

    if (wasActive) {
      final replacement = accounts.firstWhere(
        (a) => a.address.toLowerCase() != normalized,
      );
      final isStandaloneCustody =
          replacement.isStandaloneStellar || replacement.isStandaloneBitcoin;
      final family = _primaryFamily(replacement.address);
      final migrated =
          isStandaloneCustody ||
          await readVaultRecord(family, replacement.address) != null;
      final replacementPk = migrated
          ? null
          : await getLegacyPrivateKeyForAddress(replacement.address);
      if (!migrated && replacementPk == null) {
        throw Exception('Replacement wallet private key is missing');
      }
      await _secureStore.write(key: _keyAddress, value: replacement.address);
      if (migrated) {
        await _secureStore.delete(key: _keyPrivateKey);
      } else {
        await _secureStore.write(key: _keyPrivateKey, value: replacementPk!);
      }
      await _secureStore.write(key: _keyWalletName, value: replacement.name);
      if (replacement.derivationIndex != null) {
        await _setCurrentDerivationIndex(replacement.derivationIndex!);
      }
    }

    final removedAccount = accounts.removeAt(index);
    final group = removedAccount.seedGroupId;
    final removedIndex = removedAccount.derivationIndex;
    if (removedAccount.origin == WalletOrigin.derived &&
        group != null &&
        removedIndex != null) {
      await discoveryExclusions.add(group, removedIndex);
    }
    await _saveWalletAccounts(accounts);
    if (group != null && !accounts.any((a) => a.seedGroupId == group)) {
      await writeSeedDiscoveryLocked(group, null);
      await discoveryExclusions.deleteGroup(group);
      final prefs = await _prefs;
      await prefs.remove('stellar_discovery_v1_$group');
      await prefs.remove('discovery_gaps_$group');
    }
    await _deleteAccountVaults(removedAccount);
    await _secureStore.delete(key: _walletPrivateKeyKey(address));
  }

  Future<List<WalletAccount>> getWalletAccounts() async {
    final prefs = await _prefs;
    final jsonStr = prefs.getString(_keyWalletList);
    if (jsonStr == null) {
      final address = await getWalletAddress();
      if (address == null) return [];
      final name = await getWalletName() ?? 'Wallet';
      final index = await getCurrentDerivationIndex();
      return [
        WalletAccount(
          address: address,
          name: name,
          origin: WalletOrigin.derived,
          derivationIndex: index,
          seedGroupId: _legacySeedGroupId,
          createdAt: DateTime.now(),
        ),
      ];
    }
    final List<dynamic> data = jsonDecode(jsonStr) as List<dynamic>;
    final accounts = data
        .map((e) => WalletAccount.fromJson(e as Map<String, dynamic>))
        .toList();
    return _migrateLegacyDerivedSeedGroups(accounts);
  }

  Future<int> getNextDerivationIndex([String? seedGroupId]) async {
    final prefs = await _prefs;
    final normalizedSeedGroupId = _normalizeSeedGroupId(seedGroupId);
    if (normalizedSeedGroupId != null) {
      return prefs.getInt(
            _seedGroupNextDerivationIndexKey(normalizedSeedGroupId),
          ) ??
          1;
    }
    return prefs.getInt(_keyNextDerivationIndex) ?? 1;
  }

  Future<void> setNextDerivationIndex(int index, [String? seedGroupId]) async {
    final prefs = await _prefs;
    final normalizedSeedGroupId = _normalizeSeedGroupId(seedGroupId);
    await prefs.setInt(
      normalizedSeedGroupId == null
          ? _keyNextDerivationIndex
          : _seedGroupNextDerivationIndexKey(normalizedSeedGroupId),
      index,
    );
  }

  Future<int?> getCurrentDerivationIndex() async {
    final prefs = await _prefs;
    return prefs.getInt(_keyCurrentDerivationIndex);
  }

  Future<void> _setCurrentDerivationIndex(int index) async {
    final prefs = await _prefs;
    await prefs.setInt(_keyCurrentDerivationIndex, index);
  }

  Future<void> _saveWalletAccounts(List<WalletAccount> accounts) async {
    final prefs = await _prefs;
    final jsonStr = jsonEncode(accounts.map((a) => a.toJson()).toList());
    if (!await prefs.setString(_keyWalletList, jsonStr)) {
      await prefs.reload();
      throw StateError('Wallet list could not be saved');
    }
  }

  Future<void> _upsertWalletAccount(WalletAccount account) async {
    final accounts = await getWalletAccounts();
    final index = accounts.indexWhere(
      (a) => a.address.toLowerCase() == account.address.toLowerCase(),
    );
    if (index >= 0) {
      accounts[index] = account;
    } else {
      accounts.add(account);
    }
    await _saveWalletAccounts(accounts);
  }

  Future<WalletAccount?> _findWallet(String address) async {
    final accounts = await getWalletAccounts();
    try {
      return accounts.firstWhere(
        (a) => a.address.toLowerCase() == address.toLowerCase(),
      );
    } catch (_) {
      return null;
    }
  }

  String _walletPrivateKeyKey(String address) =>
      'wallet_private_key_${address.toLowerCase()}';

  String _walletMnemonicKey(String address) =>
      'mnemonic_${address.toLowerCase()}';

  String _seedGroupMnemonicKey(String seedGroupId) =>
      'mnemonic_seed_group_${seedGroupId.toLowerCase()}';

  String _seedGroupNextDerivationIndexKey(String seedGroupId) =>
      '$_keySeedGroupNextDerivationIndexPrefix${seedGroupId.toLowerCase()}';

  String? _normalizeSeedGroupId(String? seedGroupId) {
    final normalized = seedGroupId?.trim();
    if (normalized == null || normalized.isEmpty) return null;
    return normalized;
  }

  List<WalletAccount> _migrateLegacyDerivedSeedGroups(
    List<WalletAccount> accounts,
  ) {
    var changed = false;
    final migrated = accounts.map((account) {
      if (account.origin != WalletOrigin.derived ||
          _normalizeSeedGroupId(account.seedGroupId) != null) {
        return account;
      }
      changed = true;
      return WalletAccount(
        address: account.address,
        name: account.name,
        supportsBitcoin: account.supportsBitcoin,
        origin: account.origin,
        derivationIndex: account.derivationIndex,
        seedGroupId: _legacySeedGroupId,
        createdAt: account.createdAt,
        addressesByFamily: account.addressesByFamily,
      );
    }).toList();
    if (changed) {
      // Best-effort migration; callers can keep using the migrated in-memory
      // accounts even if the async persist is interrupted.
      unawaited(_saveWalletAccounts(migrated));
    }
    return migrated;
  }

  String _familyPrivateKeyKey(ChainFamily family, String address) =>
      'family_pk_${family.name}_${address.toLowerCase()}';

  Future<void> saveFamilyPrivateKey({
    required ChainFamily family,
    required String address,
    required String privateKey,
  }) => _secureStore.write(
    key: _familyPrivateKeyKey(family, address),
    value: privateKey,
  );

  Future<String?> getFamilyPrivateKey(
    ChainFamily family,
    String address,
  ) async {
    if (await readVaultRecord(family, address) != null) {
      return _vault.exportKey(family, address);
    }
    return getLegacyFamilyPrivateKey(family, address);
  }

  Future<String?> getLegacyFamilyPrivateKey(
    ChainFamily family,
    String address,
  ) => _secureStore.read(key: _familyPrivateKeyKey(family, address));

  String _backendSessionKey(String address) =>
      '$_keyBackendSessionPrefix${address.toLowerCase()}';

  String _notificationDeviceKey(String address) =>
      '$_keyNotificationDevicePrefix${address.toLowerCase()}';

  String _pushPreferenceKey(String address) =>
      '$_keyPushPreferencePrefix${address.toLowerCase()}';

  Future<void> savePasscode(String passcode) async {
    await _secureStore.write(
      key: _keyPasscode,
      value: jsonEncode(await _buildPasscodeRecord(passcode)),
    );
  }

  Future<bool> hasPasscode() async {
    final stored = await _secureStore.read(key: _keyPasscode);
    return stored != null && stored.isNotEmpty;
  }

  Future<bool> verifyPasscode(String passcode) async {
    final stored = await _secureStore.read(key: _keyPasscode);
    if (stored == null || stored.isEmpty) return false;

    final record = _decodePasscodeRecord(stored);
    if (record == null) {
      final isLegacyMatch = stored == passcode;
      if (isLegacyMatch) {
        await savePasscode(passcode);
      }
      return isLegacyMatch;
    }

    final derivedHash = await _derivePasscodeHashAsync(
      passcode: passcode,
      salt: record.salt,
      iterations: record.iterations,
      memoryPowerOf2: record.memoryPowerOf2,
    );
    return _constantTimeEquals(record.hash, derivedHash);
  }

  Future<void> deletePasscode() => _secureStore.delete(key: _keyPasscode);

  Future<int?> getPasscodeLength() async {
    final stored = await _secureStore.read(key: _keyPasscode);
    if (stored == null || stored.isEmpty) return null;
    return _decodePasscodeRecord(stored)?.length;
  }

  Future<int> getFailedAttempts() async {
    final prefs = await _prefs;
    return prefs.getInt(_keyFailedAttempts) ?? 0;
  }

  Future<void> incrementFailedAttempts() async {
    final prefs = await _prefs;
    final current = prefs.getInt(_keyFailedAttempts) ?? 0;
    await prefs.setInt(_keyFailedAttempts, current + 1);
  }

  Future<void> resetFailedAttempts() async {
    final prefs = await _prefs;
    await prefs.setInt(_keyFailedAttempts, 0);
    await prefs.remove(_keyLockoutUntil);
  }

  Future<void> setLockout() async {
    final prefs = await _prefs;
    final lockoutTime = DateTime.now()
        .add(const Duration(seconds: lockoutDurationSeconds))
        .millisecondsSinceEpoch;
    await prefs.setInt(_keyLockoutUntil, lockoutTime);
  }

  Future<DateTime?> getLockoutUntil() async {
    final prefs = await _prefs;
    final lockoutMs = prefs.getInt(_keyLockoutUntil);
    if (lockoutMs == null) return null;
    final lockoutTime = DateTime.fromMillisecondsSinceEpoch(lockoutMs);
    if (DateTime.now().isAfter(lockoutTime)) {
      await prefs.remove(_keyLockoutUntil);
      await prefs.setInt(_keyFailedAttempts, 0);
      return null;
    }
    return lockoutTime;
  }

  Future<bool> isLockedOut() async => await getLockoutUntil() != null;

  Future<void> setBiometricEnabled(bool enabled) async {
    final prefs = await _prefs;
    await prefs.setBool(_keyBiometricEnabled, enabled);
    if (!enabled) {
      await prefs.setBool(_keyFaceIdEnabled, false);
      await prefs.setBool(_keyFingerprintEnabled, false);
    }
  }

  Future<bool> isBiometricEnabled() async {
    final prefs = await _prefs;
    return (prefs.getBool(_keyBiometricEnabled) ?? false) ||
        (prefs.getBool(_keyFingerprintEnabled) ?? false) ||
        (prefs.getBool(_keyFaceIdEnabled) ?? false);
  }

  Future<void> setFaceIdEnabled(bool enabled) async {
    final prefs = await _prefs;
    await prefs.setBool(_keyFaceIdEnabled, enabled);
    if (enabled) {
      await prefs.setBool(_keyBiometricEnabled, true);
    }
  }

  Future<bool> isFaceIdEnabled() async {
    final prefs = await _prefs;
    return prefs.getBool(_keyFaceIdEnabled) ?? false;
  }

  Future<void> setFingerprintEnabled(bool enabled) async {
    final prefs = await _prefs;
    await prefs.setBool(_keyFingerprintEnabled, enabled);
    if (enabled) {
      await prefs.setBool(_keyBiometricEnabled, true);
    }
  }

  Future<bool> isFingerprintEnabled() async {
    final prefs = await _prefs;
    return prefs.getBool(_keyFingerprintEnabled) ?? false;
  }

  Future<void> setTwoFactorEnabled(bool enabled) async {
    final prefs = await _prefs;
    await prefs.setBool(_keyTwoFactorEnabled, enabled);
  }

  Future<bool> isTwoFactorEnabled() async {
    final prefs = await _prefs;
    return prefs.getBool(_keyTwoFactorEnabled) ?? false;
  }

  /// The EVM wallet that authorizes the single app-wide 2FA record.
  ///
  /// This is intentionally independent from the active wallet. The value is
  /// kept in secure storage so changing networks or wallets cannot silently
  /// select a different authenticator secret.
  Future<void> setTwoFactorAuthorityWallet(String walletAddress) {
    return _secureStore.write(
      key: _keyTwoFactorAuthorityWallet,
      value: walletAddress.trim().toLowerCase(),
    );
  }

  Future<String?> getTwoFactorAuthorityWallet() async {
    final value = await _secureStore.read(key: _keyTwoFactorAuthorityWallet);
    final normalized = value?.trim().toLowerCase();
    return normalized == null || normalized.isEmpty ? null : normalized;
  }

  Future<void> clearTwoFactorAuthorityWallet() {
    return _secureStore.delete(key: _keyTwoFactorAuthorityWallet);
  }

  Future<void> setAutoLockMinutes(int minutes) async {
    final prefs = await _prefs;
    await prefs.setInt(_keyAutoLockMinutes, minutes);
  }

  Future<int> getAutoLockMinutes() async {
    final prefs = await _prefs;
    return prefs.getInt(_keyAutoLockMinutes) ?? 1;
  }

  Future<void> setLockOnBackground(bool enabled) async {
    final prefs = await _prefs;
    await prefs.setBool(_keyLockOnBackground, enabled);
  }

  Future<bool> isLockOnBackgroundEnabled() async {
    final prefs = await _prefs;
    return prefs.getBool(_keyLockOnBackground) ?? true;
  }

  Future<void> setLanguage(String languageCode) async {
    final prefs = await _prefs;
    final normalized = LanguageUtils.normalizeLanguageCode(languageCode);
    await prefs.setString(_keyLanguage, normalized);
  }

  Future<String?> getLanguage() async {
    final prefs = await _prefs;
    final stored = prefs.getString(_keyLanguage);
    if (stored == null || stored.isEmpty) return null;
    return LanguageUtils.normalizeLanguageCode(stored);
  }

  Future<void> setCurrency(String currencyCode) async {
    final prefs = await _prefs;
    await prefs.setString(_keyCurrency, currencyCode);
  }

  Future<String> getCurrency() async {
    final prefs = await _prefs;
    return prefs.getString(_keyCurrency) ?? 'USD';
  }

  Future<void> setThemeMode(String themeMode) async {
    final prefs = await _prefs;
    await prefs.setString(_keyThemeMode, themeMode);
  }

  Future<String?> getThemeMode() async {
    final prefs = await _prefs;
    return prefs.getString(_keyThemeMode);
  }

  Future<bool> isFirstLaunch() async {
    final prefs = await _prefs;
    return prefs.getBool(_keyFirstLaunch) ?? true;
  }

  Future<void> setFirstLaunchCompleted() async {
    final prefs = await _prefs;
    await prefs.setBool(_keyFirstLaunch, false);
  }

  Future<void> setEnabledChainFamilies(Set<ChainFamily> families) async {
    final prefs = await _prefs;
    final legacy = families.difference({ChainFamily.stellar});
    if (families.isNotEmpty && legacy.isEmpty) return;
    final encoded = jsonEncode(legacy.map((f) => f.wireValue).toList());
    await prefs.setString(_keyEnabledChainFamilies, encoded);
  }

  /// Returns the persisted enabled families, or null if never set (new install).
  Future<Set<ChainFamily>?> getEnabledChainFamilies() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_keyEnabledChainFamilies);
    if (raw == null || raw.isEmpty) return null;
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<String>()
          .map(ChainFamilyCodec.tryFromWireValue)
          .whereType<ChainFamily>()
          .where((family) => family != ChainFamily.stellar)
          .toSet();
    } catch (_) {
      return null;
    }
  }

  Future<void> clearAll() => withWalletLock(_clearAll);

  Future<void> _clearAll() async {
    bitcoinAccounts.invalidateAll();
    await evmOutbound.invalidateAllAndDrain();
    await stellarAccounts.reset(() async {
      await _secureStore.deleteAll();
      final prefs = await _prefs;
      if (!await prefs.clear()) throw StateError('Wallet reset failed');
    });
  }

  Future<Map<String, dynamic>> _buildPasscodeRecord(String passcode) async {
    final saltBytes = List<int>.generate(
      _passcodeSaltLength,
      (_) => Random.secure().nextInt(256),
    );
    final salt = base64Encode(saltBytes);
    return {
      'version': _passcodeHashVersion,
      'algorithm': 'argon2id',
      'iterations': _passcodeHashIterations,
      'memoryPowerOf2': _passcodeMemoryPowerOf2,
      'length': passcode.length,
      'salt': salt,
      'hash': await _derivePasscodeHashAsync(
        passcode: passcode,
        salt: salt,
        iterations: _passcodeHashIterations,
        memoryPowerOf2: _passcodeMemoryPowerOf2,
      ),
    };
  }

  _PasscodeRecord? _decodePasscodeRecord(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final version = decoded['version'];
      final iterations = decoded['iterations'];
      final memoryPowerOf2 = decoded['memoryPowerOf2'];
      final salt = decoded['salt'];
      final hash = decoded['hash'];
      if (version != _passcodeHashVersion ||
          iterations is! int ||
          memoryPowerOf2 is! int ||
          salt is! String ||
          hash is! String) {
        return null;
      }
      final length = decoded['length'];
      return _PasscodeRecord(
        iterations: iterations,
        memoryPowerOf2: memoryPowerOf2,
        salt: salt,
        hash: hash,
        length: length is int ? length : null,
      );
    } catch (_) {
      return null;
    }
  }

  Future<String> _derivePasscodeHashAsync({
    required String passcode,
    required String salt,
    required int iterations,
    required int memoryPowerOf2,
  }) async {
    try {
      return await rust_argon2.derivePasscodeHashArgon2(
        passcode: passcode,
        saltBase64: salt,
        iterations: iterations,
        memoryPowerOf2: memoryPowerOf2,
      );
    } catch (e) {
      debugPrint('Rust Argon2 failed, falling back to Dart: $e');
      return _derivePasscodeHashDart(
        passcode: passcode,
        salt: salt,
        iterations: iterations,
        memoryPowerOf2: memoryPowerOf2,
      );
    }
  }

  String _derivePasscodeHashDart({
    required String passcode,
    required String salt,
    required int iterations,
    required int memoryPowerOf2,
  }) {
    final parameters = dart_argon2.Argon2Parameters(
      dart_argon2.Argon2Parameters.ARGON2_id,
      Uint8List.fromList(base64Decode(salt)),
      desiredKeyLength: _passcodeHashBytes,
      version: dart_argon2.Argon2Parameters.ARGON2_VERSION_13,
      iterations: iterations,
      memoryPowerOf2: memoryPowerOf2,
    );
    final generator = dart_argon2.Argon2BytesGenerator()..init(parameters);
    final result = generator.process(Uint8List.fromList(utf8.encode(passcode)));
    return base64Encode(result);
  }

  @visibleForTesting
  Future<String> derivePasscodeHashForTest({
    required String passcode,
    required String salt,
    required int iterations,
    required int memoryPowerOf2,
  }) {
    return _derivePasscodeHashAsync(
      passcode: passcode,
      salt: salt,
      iterations: iterations,
      memoryPowerOf2: memoryPowerOf2,
    );
  }

  @visibleForTesting
  String derivePasscodeHashDartForTest({
    required String passcode,
    required String salt,
    required int iterations,
    required int memoryPowerOf2,
  }) {
    return _derivePasscodeHashDart(
      passcode: passcode,
      salt: salt,
      iterations: iterations,
      memoryPowerOf2: memoryPowerOf2,
    );
  }

  bool _constantTimeEquals(String a, String b) {
    final aBytes = utf8.encode(a);
    final bBytes = utf8.encode(b);
    if (aBytes.length != bBytes.length) return false;
    var diff = 0;
    for (var i = 0; i < aBytes.length; i++) {
      diff |= aBytes[i] ^ bBytes[i];
    }
    return diff == 0;
  }
}

class _PasscodeRecord {
  const _PasscodeRecord({
    required this.iterations,
    required this.memoryPowerOf2,
    required this.salt,
    required this.hash,
    this.length,
  });

  final int iterations;
  final int memoryPowerOf2;
  final String salt;
  final String hash;
  final int? length;
}
