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

  Future<void> _runPendingDiscoveries() async {
    final attempted = <String>{};
    try {
      while (true) {
        final pending = await _storage.getPendingSeedDiscoveries();
        final next = pending.keys
            .where((group) => !attempted.contains(group))
            .firstOrNull;
        if (next == null) {
          WalletService.discoveryStatus.value = pending.isEmpty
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
    Future<bool> update(Map<String, dynamic>? progress) =>
        StorageService.withWalletLock(() async {
          if (!await isCurrent() || !guard.active) return false;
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
    var from = checkpoint['from'] as int;
    var unused = checkpoint['unused'] as int;
    var resumeUnused = unused;
    final added = (checkpoint['added'] as List).cast<int>().toSet();
    var incomplete = false;
    final seed = await NativeCrypto.mnemonicToSeed(mnemonic);
    try {
      for (var index = from; index < 20 && unused < 5; index++) {
        // Returning wipes the seed; the checkpoint resumes after unlock.
        if (!guard.active) return;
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
        if (!saved && !excluded && !added.contains(index)) {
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
        final result = await guard.saveIfStillPermitted(
          index: index,
          address: material.evmAddress,
          used: used,
          resume: () => _initializeDerivedWallet(material.evmAddress),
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
        }
        if (result == DiscoveryDecision.unused && unknown) incomplete = true;
        final definitelyUnused =
            result == DiscoveryDecision.unused &&
            !unknown &&
            !added.contains(index) &&
            !saved &&
            !excluded;
        unused = definitelyUnused ? unused + 1 : 0;
        // A retry restarts at the first account that could not be checked.
        if (!incomplete) {
          from = index + 1;
          resumeUnused = unused;
        }
        if (!await update({
          'run': checkpoint['run'],
          'from': from,
          'unused': resumeUnused,
          'added': added.toList(),
        })) {
          return;
        }
      }
      if (!incomplete) {
        await update(null);
      }
    } finally {
      seed.fillRange(0, seed.length, 0);
    }
  }

  Future<bool> _hasSeedAccountActivity({
    required String evmAddress,
    required String solanaAddress,
    required String tronAddress,
    required int derivationIndex,
  }) async {
    final checker = _seedAccountActivityChecker;
    if (checker != null) {
      return checker(
        evmAddress: evmAddress,
        solanaAddress: solanaAddress,
        tronAddress: tronAddress,
        derivationIndex: derivationIndex,
      );
    }

    return SeedAccountActivityService().hasActivity(
      evmAddress: evmAddress,
      solanaAddress: solanaAddress,
      tronAddress: tronAddress,
    );
  }

  Future<String?> _mnemonicForSeedGroup(String seedGroupId) async {
    final grouped = await _storage.getMnemonicForSeedGroup(seedGroupId);
    if (grouped != null && grouped.isNotEmpty) return grouped;

    final accounts = await getWalletAccounts();
    for (final account in accounts) {
      if (account.seedGroupId == seedGroupId) {
        final mnemonic = await _storage.getMnemonic(account.address);
        if (mnemonic != null && mnemonic.isNotEmpty) return mnemonic;
      }
    }
    return null;
  }
}
