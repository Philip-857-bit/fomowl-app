import '../../../models/wallet_account.dart';
import '../../runtime_config_service.dart';
import '../../storage_service.dart';
import '../../wallet_vault_service.dart';
import 'stellar_discovery_record_store.dart';
import '../account/stellar_rollout_policy.dart';
import '../../../models/stellar/network.dart';
import 'stellar_index_evidence.dart';

/// Uses the same run ID, save guard and exclusion set as a seed import.
/// A resumed legacy scan that began above index one still needs a full pass.
class StellarCatchUpScan {
  static const limit = 20, gap = 5;
  static int advance(int previous, IndexDecision evidence) =>
      evidence.unusedGap ? previous + 1 : 0;
  static void record(
    StellarDiscoveryRecord state,
    int index,
    IndexDecision evidence,
  ) {
    if (evidence.retryStellar) {
      state.recheck.add(index);
    } else {
      state.recheck.remove(index);
    }
    if (evidence == IndexDecision.limited) state.coverageLimited = true;
  }

  static Future<void> schedule(StorageService storage) async {
    final snapshot = RuntimeConfigService.instance.stellarPolicy;
    if (WalletVaultService.isLocked ||
        snapshot == null ||
        !StellarRolloutPolicy.mayProbe(
          snapshot.policy,
          StellarNetwork.pubnet,
          nonProduction: false,
          now: DateTime.now(),
          checkedAt: snapshot.checkedAt,
        )) {
      return;
    }
    final epoch = WalletVaultService.generation;
    await StorageService.withWalletLock(() async {
      final groups = (await storage.getWalletAccounts())
          .where((a) => a.origin == WalletOrigin.derived)
          .map((a) => a.seedGroupId)
          .whereType<String>()
          .toSet();
      final pending = await storage.getPendingSeedDiscoveries();
      for (final group in groups) {
        if (pending.containsKey(group)) continue;
        final state = await storage.stellarDiscovery.read(group);
        if (state.lastStellarScanAt != null && state.recheck.isEmpty) continue;
        if (WalletVaultService.isLocked ||
            WalletVaultService.generation != epoch) {
          return;
        }
        await storage.writeSeedDiscoveryLocked(group, {
          'run': DateTime.now().microsecondsSinceEpoch,
          'from': 0,
          'unused': 0,
          'added': <int>[],
          'stellarOnly': true,
          if (state.lastStellarScanAt != null) 'retryOnly': true,
        });
      }
    });
  }
}
