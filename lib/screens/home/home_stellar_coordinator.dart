import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_environment.dart';
import '../../constants/app_colors.dart';
import '../../features/burst/burst_native_screen.dart';
import '../../features/burst/burst_theme.dart';
import '../../features/mini_apps/mini_app_host_screen.dart';
import '../../features/mini_apps/mini_app_registry.dart';
import '../../models/chain.dart';
import '../../models/network_entry.dart';
import '../../models/stellar/network.dart';
import '../../services/blockchain_service.dart';
import '../../services/stellar/account/stellar_home_balance_service.dart';
import '../../services/stellar/account/stellar_receive_service.dart';
import '../../utils/toast_utils.dart';
import '../profile/add_network_screen.dart';
import 'widgets/network_selector_sheet.dart';

class StellarSnapshotLoadResult {
  const StellarSnapshotLoadResult({
    required this.targets,
    required this.snapshot,
  });

  final List<ReceiveTarget> targets;
  final StellarHomeSnapshot? snapshot;
}

/// Coordinates Stellar snapshot resolution for [HomeScreen] without bloating
/// the main state class.
Future<StellarSnapshotLoadResult?> resolveHomeStellarSnapshot({
  required String targetAddress,
  required BlockchainService? blockchain,
  required StellarHomeBalanceService balanceService,
  required bool Function() isStillCurrent,
}) async {
  if (targetAddress.isEmpty) {
    if (blockchain?.activeStellarViewNetwork != null) {
      blockchain!.setActiveStellarViewNetwork(null);
    }
    return const StellarSnapshotLoadResult(targets: [], snapshot: null);
  }
  final targets = await balanceService.choices(targetAddress);
  if (!isStillCurrent()) return null;
  if (targets.isEmpty) {
    if (blockchain?.activeStellarViewNetwork != null) {
      blockchain!.setActiveStellarViewNetwork(null);
    }
    return const StellarSnapshotLoadResult(targets: [], snapshot: null);
  }
  final admitted = {for (final t in targets) t.network};
  var preferred = blockchain?.activeStellarViewNetwork;
  if (preferred == null && blockchain != null) {
    final saved = await blockchain.stellarSelection.read(admitted: admitted);
    if (!isStillCurrent()) return null;
    if (saved != null && admitted.contains(saved)) {
      preferred = saved;
      blockchain.setActiveStellarViewNetwork(saved);
    }
  } else if (preferred != null && !admitted.contains(preferred)) {
    preferred = null;
    blockchain?.setActiveStellarViewNetwork(null);
  }
  final target = preferred != null
      ? targets.firstWhere((t) => t.network == preferred)
      : targets.firstWhere(
          (t) => t.network == StellarNetwork.pubnet,
          orElse: () => targets.first,
        );
  final next = await balanceService.loadTarget(target);
  if (!isStillCurrent()) return null;
  return StellarSnapshotLoadResult(targets: targets, snapshot: next);
}

Future<void> openHomeOwlletPayDeposit({
  required BuildContext context,
  required Future<void> Function() refreshBalancesAfterMiniApp,
}) async {
  final blockchain = context.read<BlockchainService>();
  if (blockchain.activeStellarViewNetwork == null &&
      blockchain.activeFamily == ChainFamily.bitcoin) {
    ToastUtils.showInfo('Bitcoin payments are not available yet.');
    return;
  }
  final base = OwlletMiniApps.owlletPay.configuredLaunchUri;
  final depositUrl = base?.replace(path: '/deposit').toString();
  await Navigator.pushNamed(
    context,
    '/owllet-pay',
    arguments: MiniAppHostArguments(
      miniAppId: 'owllet_pay',
      launchSource: 'home_deposit',
      initialUrl: depositUrl,
    ),
  );
  if (!context.mounted) return;
  final wallet = blockchain.activeWalletAddress.trim();
  if (wallet.isNotEmpty) {
    await blockchain.requestTransactionBalanceRefresh(
      walletAddress: wallet,
      networkKey: blockchain.activeNetworkKey,
      family: 'transfer',
      operationReference:
          'owllet-pay-deposit-return-${DateTime.now().microsecondsSinceEpoch}',
    );
  }
  if (context.mounted) {
    await refreshBalancesAfterMiniApp();
  }
}

void openHomeCashInWithdraw(BuildContext context) {
  final base = OwlletMiniApps.owlletPay.configuredLaunchUri;
  final withdrawUrl = base?.replace(path: '/withdraw').toString();
  Navigator.pushNamed(
    context,
    '/owllet-pay',
    arguments: MiniAppHostArguments(
      miniAppId: 'owllet_pay',
      launchSource: 'home_withdraw',
      initialUrl: withdrawUrl,
    ),
  );
}

Future<void> openHomeNativeBurst(BuildContext context) async {
  var production = false;
  if (AppEnvironment.backendHost == 'corestaging.owlletapp.com') {
    final selection = await showModalBottomSheet<bool>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('Staging Burst'),
              onTap: () => Navigator.pop(sheetContext, false),
            ),
            ListTile(
              title: const Text('Production Burst'),
              subtitle: const Text('Use live campaigns and transactions'),
              onTap: () => Navigator.pop(sheetContext, true),
            ),
          ],
        ),
      ),
    );
    if (selection == null || !context.mounted) return;
    production = selection;
  }
  await Navigator.of(context).push(
    BurstPageRoute<void>(
      builder: (_) => BurstNativeScreen(production: production),
    ),
  );
}

void showHomeNetworkSelector({
  required BuildContext context,
  required List<ReceiveTarget> stellarTargets,
  required Future<void> Function() onReloadStellar,
}) {
  final blockchain = Provider.of<BlockchainService>(context, listen: false);
  final entries = <NetworkEntry>[
    ...blockchain.networkEntries,
    if (blockchain.stellarNetworkEnabled)
      for (final t in stellarTargets) StellarNetworkEntry(t.network),
  ];
  final admittedStellar = {for (final t in stellarTargets) t.network};
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.cardDark,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => NetworkSelectorSheet(
      entries: entries,
      activeNetworkKey: blockchain.activeViewNetworkKey,
      onSelect: (entry) {
        if (entry is StellarNetworkEntry) {
          blockchain.setActiveStellarViewNetwork(entry.network);
          unawaited(
            blockchain.stellarSelection.select(
              entry.network,
              admitted: admittedStellar,
            ),
          );
          unawaited(onReloadStellar());
        } else {
          blockchain.setActiveStellarViewNetwork(null);
          unawaited(blockchain.stellarSelection.clear());
          blockchain.setActiveNetworkKey(entry.networkKey);
        }
        Navigator.pop(ctx);
      },
      onAddCustomNetwork: blockchain.enabledFamilies.contains(ChainFamily.evm)
          ? () async {
              Navigator.pop(ctx);
              await Navigator.pushNamed(context, '/add-network');
            }
          : null,
      onEditCustom: (chain) async {
        Navigator.pop(ctx);
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => AddNetworkScreen(existing: chain)),
        );
      },
      onDeleteCustom: (chain) async {
        Navigator.pop(ctx);
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogCtx) => AlertDialog(
            backgroundColor: AppColors.cardDark,
            title: Text(
              'Remove ${chain.name}?',
              style: const TextStyle(color: Colors.white),
            ),
            content: const Text(
              'This removes the custom network from this device.',
              style: TextStyle(color: Colors.white70),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx, false),
                child: const Text(
                  'Cancel',
                  style: TextStyle(color: Colors.white54),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx, true),
                child: const Text(
                  'Remove',
                  style: TextStyle(color: AppColors.accentRed),
                ),
              ),
            ],
          ),
        );
        if (confirmed == true) {
          await blockchain.removeCustomChain(chain.chainId);
        }
      },
    ),
  );
}
