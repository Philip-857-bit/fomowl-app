import '../../models/wallet_account.dart';
import '../storage_service.dart';
import '../wallet_vault_service.dart';

enum DiscoveryDecision { stop, excluded, alreadyPresent, resume, save, unused }

/// Shared by seed discovery and later catch-up scans. Evidence is collected
/// before entry. Only local persistence and provisioning run inside the lock.
class DiscoverySaveGuard {
  final StorageService storage;
  final String group;
  final Future<bool> Function() isCurrent;
  final int _session;

  DiscoverySaveGuard(this.storage, this.group, this.isCurrent)
    : _session = WalletVaultService.generation;

  bool get active =>
      !WalletVaultService.isLocked && _session == WalletVaultService.generation;

  static DiscoveryDecision decide({
    required bool active,
    required bool current,
    required bool groupExists,
    required bool excluded,
    required bool saved,
    required bool used,
  }) {
    if (!active || !current || !groupExists) return DiscoveryDecision.stop;
    if (excluded) return DiscoveryDecision.excluded;
    if (saved) return DiscoveryDecision.resume;
    return used ? DiscoveryDecision.save : DiscoveryDecision.unused;
  }

  Future<DiscoveryDecision> saveIfStillPermitted({
    required int index,
    required String address,
    required bool used,
    required Future<void> Function() save,
    required Future<void> Function() resume,
  }) => StorageService.withWalletLock(() async {
    if (!active || !await isCurrent()) return DiscoveryDecision.stop;
    final accounts = await storage.getWalletAccounts();
    final seedAccounts = accounts.where(
      (a) => a.origin == WalletOrigin.derived && a.seedGroupId == group,
    );
    final existing = seedAccounts
        .where((a) => a.derivationIndex == index)
        .firstOrNull;
    final identity = address.toLowerCase();
    if (existing != null && existing.address.toLowerCase() != identity) {
      return DiscoveryDecision.stop;
    }
    // The same key may already be imported independently. Never overwrite
    // its origin or try to provision it as part of this seed group.
    if (existing == null &&
        seedAccounts.isNotEmpty &&
        accounts.any((a) => a.address.toLowerCase() == identity)) {
      return DiscoveryDecision.alreadyPresent;
    }
    final excluded = await storage.discoveryExclusions.contains(group, index);
    final decision = decide(
      active: active,
      current: true,
      groupExists: seedAccounts.isNotEmpty,
      excluded: excluded,
      saved: existing != null,
      used: used,
    );
    if (decision == DiscoveryDecision.save) await save();
    if (decision == DiscoveryDecision.resume) await resume();
    return active ? decision : DiscoveryDecision.stop;
  });
}
