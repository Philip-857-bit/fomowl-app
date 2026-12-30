import 'dart:math';
import 'package:flutter/foundation.dart';
import '../../../models/stellar/network.dart';
import '../../../models/wallet_account.dart';
import '../../native_crypto.dart';
import '../../runtime_config_service.dart';
import '../../storage_service.dart';
import '../../wallet_vault_service.dart';
import '../crypto/stellar_native_crypto.dart';
import '../network/endpoints/meta_client.dart';
import '../network/stellar_http_transport.dart';
import 'stellar_account_store.dart';
import 'stellar_admission_service.dart';

enum ProvisionResult { ready, unavailable, retry }

class StellarProvisioningService {
  final StorageService storage;
  StellarProvisioningService(this.storage);
  static const _crypto = StellarNativeCrypto();
  static final _pending =
      <(Object, int, int, StellarNetwork), Future<ProvisionResult>>{};
  static final retryNeeded = ValueNotifier<Set<(String, StellarNetwork)>>({});

  Future<void> ensureActive([String? expected]) async {
    if (WalletVaultService.isLocked ||
        RuntimeConfigService.instance.stellarPolicy?.policy.stellarEnabled !=
            true) {
      return;
    }
    final epoch = WalletVaultService.generation;
    final address = await storage.getWalletAddress();
    if (address == null ||
        (expected != null && expected.toLowerCase() != address.toLowerCase())) {
      return;
    }
    final wallet = (await storage.getWalletAccounts())
        .where((w) => w.address.toLowerCase() == address.toLowerCase())
        .firstOrNull;
    if (wallet == null ||
        (wallet.origin != WalletOrigin.derived &&
            !wallet.isStandaloneStellar)) {
      return;
    }
    final admission = StellarAdmissionService(
      RuntimeConfigService.instance,
      wallet,
      storage.stellarAccounts.publicStore,
    );
    try {
      for (final network in StellarNetwork.values) {
        if (!admission.mayProbe(network)) continue;
        final transport = StellarHttpTransport(
          address,
          allowed: (n, op) => op == 'getCapabilities' && admission.mayProbe(n),
        );
        try {
          final ok = await admission.checkAvailability(
            network,
            transport.capabilities,
          );
          if (epoch != WalletVaultService.generation ||
              WalletVaultService.isLocked) {
            return;
          }
          if (ok) {
            await ensureWallet(
              wallet,
              network,
              admitted: () => admission.isAdmitted(network),
            );
          } else {
            _retry(address, network, true);
          }
        } finally {
          transport.dispose();
        }
      }
    } finally {
      admission.dispose();
    }
  }

  void _retry(String address, StellarNetwork network, bool failed) {
    final key = (address.toLowerCase(), network);
    final updated = {...retryNeeded.value};
    if (failed) {
      updated.add(key);
    } else {
      updated.remove(key);
    }
    retryNeeded.value = Set.unmodifiable(updated);
  }

  Future<ProvisionResult> ensureWallet(
    WalletAccount wallet,
    StellarNetwork network, {
    required bool Function() admitted,
  }) {
    final isStandalone = wallet.isStandaloneStellar;
    if ((wallet.origin != WalletOrigin.derived && !isStandalone) ||
        WalletVaultService.isLocked ||
        !admitted()) {
      return Future.value(ProvisionResult.unavailable);
    }
    final store = storage.stellarAccounts;
    final address = wallet.address;
    final index = isStandalone ? 0 : (wallet.derivationIndex ?? 0);
    final generation = WalletVaultService.generation;
    final token = store.capture(address);
    final key = (token, generation, index, network);
    bool current() =>
        !WalletVaultService.isLocked &&
        generation == WalletVaultService.generation &&
        identical(token, store.capture(address)) &&
        admitted();
    void check() {
      if (!current()) throw StateError('Stellar provisioning cancelled');
    }

    return _pending.putIfAbsent(key, () async {
      try {
        if (isStandalone) {
          final record = await store.read(address, index, generation: token);
          if (record == null) throw StateError('Missing vault');
          try {
            check();
            if (record.gAddress != address) {
              throw StateError('Stored address mismatch');
            }
            await _crypto.verifyVault(
              address,
              record.encryptedVault,
              record.wrappingKey,
            );
            check();
            await store.publicStore.admit(
              address,
              generation: token,
              index: index,
              gAddress: address,
              stillValid: current,
              admission: (
                network: network,
                admittedAt: DateTime.now().toUtc(),
                policyStage: 'enabled',
              ),
            );
            check();
          } finally {
            record.wipe();
          }
          _retry(address, network, false);
          return ProvisionResult.ready;
        }
        final phrase = await storage.getMnemonicForSeedWallet(address);
        check();
        if (phrase == null || phrase.isEmpty) {
          throw StateError('Seed unavailable');
        }
        final seed = await NativeCrypto.mnemonicToSeed(phrase);
        try {
          check();
          final existing = await NativeCrypto.deriveEvmAddressFromSeed(
            seed,
            index,
          );
          if (existing.toLowerCase() != address.toLowerCase()) {
            throw StateError('Wallet identity mismatch');
          }
          check();
          final g = await _crypto.derive(seed, index);
          check();
          var record = await store.read(address, index, generation: token);
          if (record == null) {
            check();
            final rng = Random.secure();
            final wrapping = Uint8List(32);
            try {
              for (var i = 0; i < wrapping.length; i++) {
                wrapping[i] = rng.nextInt(256);
              }
              final sealed = await _crypto.seal(seed, index, wrapping);
              check();
              if (sealed.address != g) {
                throw StateError('Sealed address mismatch');
              }
              await store.createIfAbsent(
                address,
                index,
                StellarVaultRecord(g, sealed.encryptedVault, wrapping),
                generation: token,
                stillValid: current,
              );
            } finally {
              wrapping.fillRange(0, wrapping.length, 0);
            }
            check();
            record = await store.read(address, index, generation: token);
          }
          if (record == null) throw StateError('Missing vault');
          try {
            check();
            if (record.gAddress != g) {
              throw StateError('Stored address mismatch');
            }
            await _crypto.verifyVault(
              g,
              record.encryptedVault,
              record.wrappingKey,
            );
            check();
            await store.publicStore.admit(
              address,
              generation: token,
              index: index,
              gAddress: g,
              stillValid: current,
              admission: (
                network: network,
                admittedAt: DateTime.now().toUtc(),
                policyStage: 'enabled',
              ),
            );
            check();
          } finally {
            record.wipe();
          }
        } finally {
          seed.fillRange(0, seed.length, 0);
        }
        _retry(address, network, false);
        return ProvisionResult.ready;
      } catch (_) {
        if (identical(token, store.capture(address))) {
          _retry(address, network, true);
        }
        return ProvisionResult.retry;
      } finally {
        _pending.remove(key);
      }
    });
  }
}
