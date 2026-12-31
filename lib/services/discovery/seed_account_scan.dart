part of '../wallet_service.dart';

extension _SeedAccountScan on WalletService {
  Future<int> _importIndex(String group) async {
    final excluded = await _storage.discoveryExclusions.read(group);
    if (!excluded.contains(0)) return 0;
    for (final account in await _storage.getWalletAccounts()) {
      final index = account.derivationIndex;
      if (account.seedGroupId == group &&
          account.origin == WalletOrigin.derived &&
          index != null &&
          !excluded.contains(index)) {
        return index;
      }
    }
    throw StateError('No remaining seed account');
  }

  Future<void> _drainDiscoveryRequests() async {
    try {
      do {
        WalletService._discoveryRequested = false;
        await _runPendingDiscoveries();
      } while (WalletService._discoveryRequested);
    } finally {
      WalletService._discovery = null;
    }
  }

  Future<void> _runPendingDiscoveries() async {
    final attempted = <String>{};
    var needsRetry = false;
    try {
      // Clear legacy auto-scheduled stellarOnly catch-up checkpoints so
      // existing wallets never spin or show "Account recovery paused".
      final initialPending = await _storage.getPendingSeedDiscoveries();
      for (final entry in initialPending.entries) {
        final checkpoint = entry.value;
        if (checkpoint is Map && checkpoint['stellarOnly'] == true) {
          await StorageService.withWalletLock(() async {
            await _storage.writeSeedDiscoveryLocked(entry.key, null);
            final record = await _storage.stellarDiscovery.read(entry.key);
            if (record.recheck.isNotEmpty) {
              record.recheck.clear();
              await _storage.stellarDiscovery.saveLocked(entry.key, record);
            }
          });
        }
      }
      while (true) {
        final pending = await _storage.getPendingSeedDiscoveries();
        final next = pending.keys
            .where((group) => !attempted.contains(group))
            .firstOrNull;
        if (next == null) {
          WalletService._stellarRecheckPending = needsRetry;
          WalletService.discoveryStatus.value = pending.isEmpty && !needsRetry
              ? SeedDiscoveryStatus.idle
              : SeedDiscoveryStatus.paused;
          return;
        }
        WalletService.discoveryStatus.value = SeedDiscoveryStatus.searching;
        attempted.add(next);
        try {
          await _discoverSeedAccounts(
            next,
            pending[next] as Map<String, dynamic>,
          );
          if ((await _storage.stellarDiscovery.read(next)).recheck.isNotEmpty) {
            needsRetry = true;
          }
        } catch (error) {
          debugPrint(
            '[WalletService] Seed account discovery paused: ${error.runtimeType}',
          );
        }
      }
    } catch (error) {
      WalletService.discoveryStatus.value = SeedDiscoveryStatus.paused;
      debugPrint('[WalletService] Seed account discovery unavailable: $error');
    }
  }

  Future<void> _discoverSeedAccounts(
    String seedGroupId,
    Map<String, dynamic> checkpoint,
  ) async {
    if (WalletVaultService.isLocked) return;
    // A reset or a fresh import of this phrase invalidates an in-flight scan.
    Future<bool> isCurrent() async {
      final pending = await _storage.getPendingSeedDiscoveries();
      return pending.containsKey(seedGroupId) &&
          pending[seedGroupId]['run'] == checkpoint['run'];
    }

    final guard = DiscoverySaveGuard(_storage, seedGroupId, isCurrent);
    StellarDiscoveryRecord? progressRecord;
    Future<bool> update(Map<String, dynamic>? progress) =>
        StorageService.withWalletLock(() async {
          if (!await isCurrent() || !guard.active) return false;
          final record = progressRecord;
          if (record != null) {
            await _storage.stellarDiscovery.saveLocked(seedGroupId, record);
            if (!guard.active) return false;
          }
          await _storage.writeSeedDiscoveryLocked(seedGroupId, progress);
          return true;
        });
    Future<List<WalletAccount>> groupAccounts() async =>
        (await _storage.getWalletAccounts())
            .where((account) => account.seedGroupId == seedGroupId)
            .toList();
    final accounts = await groupAccounts();
    final mnemonic = accounts.isEmpty
        ? null
        : await _mnemonicForSeedGroup(seedGroupId);
    if (accounts.isEmpty) {
      await update(null);
      return;
    }
    if (mnemonic == null || mnemonic.isEmpty) return;
    final identity = accounts
        .firstWhere(
          (account) => account.derivationIndex == 0,
          orElse: () => accounts.first,
        )
        .address;
    final stellarOnly = checkpoint['stellarOnly'] == true;
    final retryOnly = checkpoint['retryOnly'] == true;

    final probe = await StellarDiscoveryProbe.start(
      _storage,
      accounts.firstWhere((a) => a.address == identity),
      () => guard.active,
    );
    if (stellarOnly && probe == null) {
      await update(null);
      return;
    }
    var from = checkpoint['from'] as int;
    var unused = checkpoint['unused'] as int;
    var resumeUnused = unused;
    final added = (checkpoint['added'] as List).cast<int>().toSet();
    var incomplete = false;
    final initial = from;
    Uint8List? buffer;
    try {
      if (!guard.active || !await isCurrent()) return;
      final state = probe == null
          ? StellarDiscoveryRecord()
          : await _storage.stellarDiscovery.read(seedGroupId);
      if (probe != null) progressRecord = state;
      final seed = buffer = await NativeCrypto.mnemonicToSeed(mnemonic);
      if (probe != null) {
        final anchor = accounts.firstWhere((a) => a.address == identity);
        final derived = await NativeCrypto.deriveEvmAddressFromSeed(
          seed,
          anchor.derivationIndex ?? 0,
        );
        if (derived.toLowerCase() != identity.toLowerCase()) {
          throw StateError('Discovery seed identity mismatch');
        }
      }
      for (
        var index = from;
        index < StellarCatchUpScan.limit && unused < StellarCatchUpScan.gap;
        index++
      ) {
        // Returning wipes the seed; the checkpoint resumes after unlock.
        if (!guard.active) return;
        if (retryOnly && !state.recheck.contains(index)) continue;
        final current = await groupAccounts();
        if (current.isEmpty) break;
        final saved = current.any((a) => a.derivationIndex == index);
        final excluded = await _storage.discoveryExclusions.contains(
          seedGroupId,
          index,
        );
        if (!await isCurrent() || !guard.active) return;
        final material = await _deriveWalletMaterialFromSeed(seed, index);
        if (!guard.active) return;
        var used = false;
        var unknown = false;
        final candidate = !saved && !excluded && !added.contains(index);
        if (candidate && !stellarOnly) {
          try {
            used = await _hasSeedAccountActivity(
              evmAddress: material.evmAddress,
              solanaAddress: material.solanaAddress,
              tronAddress: material.tronAddress,
              derivationIndex: index,
            );
          } catch (error) {
            unknown = true;
            debugPrint('[WalletService] Account $index unchecked: $error');
          }
          if (!guard.active) return;
          if (!used && _bitcoinDiscoveryEnabled()) {
            try {
              used = await _bitcoinSeedDiscovery.hasActivity(
                seed,
                identity,
                index,
              );
            } catch (error) {
              unknown = true;
              debugPrint('[WalletService] Bitcoin $index unchecked: $error');
            }
          }
        }
        if (!guard.active || !await isCurrent()) return;
        final stellar = candidate && !used && probe != null
            ? await probe.check(seed, index)
            : null;
        if (!guard.active || !await isCurrent()) return;
        final decision = evaluateIndex(
          saved: saved,
          excluded: excluded || added.contains(index),
          legacy: used
              ? LegacyEvidence.positive
              : unknown
              ? LegacyEvidence.pending
              : LegacyEvidence.negative,
          stellar: stellar != null && probe?.available != true
              ? unavailableActivity
              : stellar,
        );
        if (stellarOnly && probe?.available != true) return;
        final result = await guard.saveIfStillPermitted(
          index: index,
          address: material.evmAddress,
          used: decision == IndexDecision.used,
          resume: () =>
              _initializeDerivedWallet(material.evmAddress, active: false),
          save: () => _saveDerivedWalletMaterial(
            material,
            mnemonic: mnemonic,
            walletName: 'Wallet ${index + 1}',
            seedGroupId: seedGroupId,
            makeActive: false,
          ),
        );
        if (result == DiscoveryDecision.stop) return;
        if (result == DiscoveryDecision.save ||
            result == DiscoveryDecision.resume) {
          WalletService.accountsRevision.value++;
          added.add(index);
          if (probe != null && guard.active && await isCurrent()) {
            final registered = (await groupAccounts())
                .where(
                  (a) =>
                      a.address.toLowerCase() ==
                      material.evmAddress.toLowerCase(),
                )
                .firstOrNull;
            if (registered != null) await probe.provision(_storage, registered);
          }
        }
        final effective = result == DiscoveryDecision.unused
            ? decision
            : IndexDecision.saved;
        if (effective.retryLegacy) incomplete = true;
        if (probe != null) {
          StellarCatchUpScan.record(state, index, effective);
        }
        unused = retryOnly ? 0 : StellarCatchUpScan.advance(unused, effective);
        // A retry restarts at the first account that could not be checked.
        if (!incomplete) {
          from = index + 1;
          resumeUnused = unused;
        }
        if (!await update({
          ...checkpoint,
          'stellarFromStart':
              probe != null &&
              (initial <= 1 || checkpoint['stellarFromStart'] == true),
          'from': from,
          'unused': resumeUnused,
          'added': added.toList(),
        })) {
          return;
        }
      }
      if (probe != null) {
        if ((initial <= 1 || checkpoint['stellarFromStart'] == true) &&
            !retryOnly) {
          state.lastStellarScanAt = DateTime.now().toUtc();
        }
        await StorageService.withWalletLock(() async {
          if (guard.active && await isCurrent()) {
            await _storage.stellarDiscovery.saveLocked(seedGroupId, state);
          }
        });
      }
      if (!incomplete) {
        final finished = await update(null);
        if (finished && probe != null && state.lastStellarScanAt == null) {
          WalletService._discoveryRequested = true;
        }
      }
    } finally {
      probe?.dispose();
      buffer?.fillRange(0, buffer.length, 0);
    }
  }
}
