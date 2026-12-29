part of '../wallet_service.dart';

extension _SeedActivityLookup on WalletService {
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
