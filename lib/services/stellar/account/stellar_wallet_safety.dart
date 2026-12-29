import '../../../models/stellar/network.dart';
import '../../../models/wallet_account.dart';
import '../../storage_service.dart';
import '../submission/journal_store.dart';

class StellarWalletSafety {
  final StorageService storage;
  StellarWalletSafety(this.storage);

  Future<bool> removalWarning([String? wallet]) async {
    try {
      final wallets = wallet == null
          ? (await storage.getWalletAccounts()).map((a) => a.address)
          : [wallet];
      for (final id in wallets) {
        for (final network in StellarNetwork.values) {
          final snapshot = await JournalStore(
            storage.stellarAccounts,
            id,
            network,
          ).snapshot();
          if (snapshot.active.isNotEmpty) return true;
        }
      }
      return false;
    } catch (_) {
      // Unreadable storage cannot establish that there is no outstanding payment.
      return true;
    }
  }

  Future<({bool retry, bool limited})> coverage(
    List<WalletAccount> accounts,
  ) async {
    var retry = false, limited = false;
    for (final group
        in accounts.map((a) => a.seedGroupId).whereType<String>().toSet()) {
      final state = await storage.stellarDiscovery.read(group);
      retry = retry || state.recheck.isNotEmpty;
      limited = limited || state.coverageLimited;
    }
    return (retry: retry, limited: limited);
  }
}
