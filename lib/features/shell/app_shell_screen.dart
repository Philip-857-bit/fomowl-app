import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../screens/home/home_screen.dart';
import '../../screens/swap/swap_screen.dart';
import '../../services/blockchain_service.dart';
import '../../models/chain.dart';
import '../discover/discover_screen.dart';
import '../mini_apps/mini_app_host_screen.dart';
import '../../services/runtime_config_service.dart';
import '../../services/wallet_service.dart';
import '../../services/wallet_vault_service.dart';
import 'app_shell_bottom_navigation.dart';
import 'app_shell_controller.dart';

class AppShellScreen extends StatefulWidget {
  const AppShellScreen({super.key, this.walletPage});

  /// Optional wallet presentation; shell navigation and lifecycle remain owned
  /// here, independently of the wallet dashboard's data loading.
  final Widget? walletPage;

  @override
  State<AppShellScreen> createState() => _AppShellScreenState();
}

class _AppShellScreenState extends State<AppShellScreen> {
  final RuntimeConfigService _runtimeConfig = RuntimeConfigService.instance;
  bool _appliedInitialArgs = false;
  bool _openingOwlletPay = false;
  int _walletRefreshRevision = 0;

  @override
  void initState() {
    super.initState();
    _runtimeConfig.addListener(_recoverFromDisabledFeature);
    _runtimeConfig.addListener(_provisionStellar);
    WalletService.discoveryStatus.addListener(_retryDiscovery);
    unawaited(_migrateWalletVaults());
    unawaited(WalletService().resumeSeedAccountDiscovery());
  }

  Timer? _retryTimer;
  int _retryStep = 0;

  void _retryDiscovery() {
    _retryTimer?.cancel();
    final status = WalletService.discoveryStatus.value;
    if (status == SeedDiscoveryStatus.idle) _retryStep = 0;
    if (status != SeedDiscoveryStatus.paused ||
        !WalletService.stellarRecheckPending) {
      return;
    }
    const seconds = [30, 60, 120, 300];
    final delay = seconds[_retryStep];
    if (_retryStep < seconds.length - 1) _retryStep++;
    _retryTimer = Timer(Duration(seconds: delay), () {
      final policy = _runtimeConfig.stellarPolicy?.policy;
      if (mounted &&
          !WalletVaultService.isLocked &&
          policy != null &&
          policy.stellarEnabled &&
          !policy.stellarEmergencyShutdown) {
        unawaited(WalletService().resumeSeedAccountDiscovery());
      }
    });
  }

  DateTime? _lastStellarCheck;

  void _provisionStellar() {
    final checkedAt = _runtimeConfig.stellarPolicy?.checkedAt;
    if (!mounted || checkedAt == _lastStellarCheck) return;
    _lastStellarCheck = checkedAt;
    unawaited(WalletService().ensureActiveStellar());
  }

  Future<void> _migrateWalletVaults() async {
    try {
      await WalletService().migrateWalletVaults();
      _provisionStellar();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Some wallets could not be opened. Please try again.'),
        ),
      );
    }
  }

  @override
  void dispose() {
    _runtimeConfig.removeListener(_recoverFromDisabledFeature);
    _runtimeConfig.removeListener(_provisionStellar);
    WalletService.discoveryStatus.removeListener(_retryDiscovery);
    _retryTimer?.cancel();
    super.dispose();
  }

  void _recoverFromDisabledFeature() {
    if (!mounted || _canOpenTradingScreen()) {
      return;
    }
    final controller = context.read<AppShellController>();
    if (controller.currentTab == AppShellTab.swap) {
      controller.selectTab(AppShellTab.wallet);
    }
  }

  void _selectTab(AppShellTab tab) {
    if (tab == AppShellTab.swap && !_canOpenTradingScreen()) {
      _showUnavailable(RuntimeFeature.swaps);
      return;
    }
    context.read<AppShellController>().selectTab(tab);
  }

  bool _canOpenTradingScreen() {
    final blockchain = context.read<BlockchainService>();
    final isStellar = blockchain.activeStellarViewNetwork != null;
    // Bitcoin's destination exposes Bridge only and enforces route/runtime
    // availability itself. Keep it reachable for network selection and review.
    if (!isStellar && blockchain.activeFamily == ChainFamily.bitcoin) {
      return true;
    }
    return _runtimeConfig.snapshot.allowsTradingScreen(
      limitSupported:
          !isStellar &&
          (blockchain.activeFamily == ChainFamily.evm ||
              blockchain.activeFamily == ChainFamily.solana),
    );
  }

  void _showUnavailable(RuntimeFeature feature) {
    if (!_runtimeConfig.hasPolicy && _runtimeConfig.refreshFailed) {
      unawaited(_runtimeConfig.refresh(force: true));
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_runtimeConfig.unavailableMessageFor(feature))),
    );
  }

  Future<void> _openOwlletPay() async {
    if (_openingOwlletPay) {
      return;
    }
    if (!_runtimeConfig.snapshot.allows(RuntimeFeature.miniApps)) {
      _showUnavailable(RuntimeFeature.miniApps);
      return;
    }
    _openingOwlletPay = true;
    try {
      await Navigator.of(context).pushNamed(
        '/owllet-pay',
        arguments: const MiniAppHostArguments(
          miniAppId: 'owllet_pay',
          launchSource: 'bottom_nav_pay',
        ),
      );
    } finally {
      _openingOwlletPay = false;
      if (mounted) {
        // Home stays mounted inside IndexedStack while OwlletPay is open.
        // Invalidate the active-chain snapshot before triggering its live read.
        final blockchain = context.read<BlockchainService>();
        final wallet = blockchain.activeWalletAddress.trim();
        if (wallet.isNotEmpty) {
          await blockchain.requestTransactionBalanceRefresh(
            walletAddress: wallet,
            networkKey: blockchain.activeNetworkKey,
            family: 'transfer',
            operationReference:
                'owllet-pay-return-${DateTime.now().microsecondsSinceEpoch}',
          );
        }
        if (mounted) {
          setState(() => _walletRefreshRevision += 1);
        }
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_appliedInitialArgs) {
      return;
    }
    _appliedInitialArgs = true;
    final args = ModalRoute.of(context)?.settings.arguments;
    final initialIndex = switch (args) {
      int value => value,
      String value => int.tryParse(value),
      Map<String, dynamic> value => switch (value['tab']) {
        int tab => tab,
        String tab => int.tryParse(tab),
        _ => null,
      },
      _ => null,
    };
    final initialDiscoverUrl = switch (args) {
      Map<String, dynamic> value => value['discoverUrl']?.toString(),
      _ => null,
    };
    if (initialDiscoverUrl != null && initialDiscoverUrl.trim().isNotEmpty) {
      context.read<AppShellController>().openDiscoverUrl(initialDiscoverUrl);
    }
    if (initialIndex != null) {
      final tab = initialIndex >= 0 && initialIndex < AppShellTab.values.length
          ? AppShellTab.values[initialIndex]
          : null;
      if (tab != null && (tab != AppShellTab.swap || _canOpenTradingScreen())) {
        context.read<AppShellController>().selectTab(tab);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppShellController>();
    // The shell is the root route. Without this guard, the hardware back button
    // pops the shell off the Navigator, leaving an empty stack (black screen).
    // Standard Android behavior: back from a sub-tab returns to the first tab;
    // back from the first tab backgrounds the app instead of popping the route.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) {
          return;
        }
        // On the Discover tab, let the in-app browser go back (page history /
        // close page) before leaving the tab.
        if (controller.currentTab == AppShellTab.discover &&
            await controller.handleDiscoverBack()) {
          return;
        }
        if (controller.currentTab != AppShellTab.wallet) {
          controller.selectTab(AppShellTab.wallet);
        } else {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        body: IndexedStack(
          index: controller.currentIndex,
          children: [
            widget.walletPage ??
                HomeScreen(
                  showBottomNavigation: false,
                  refreshRevision: _walletRefreshRevision,
                ),
            const SwapScreen(showBottomNavigation: false),
            const DiscoverScreen(),
          ],
        ),
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (controller.currentTab == AppShellTab.wallet)
              _RecoveryNotice(
                onDismiss: () {
                  _retryTimer?.cancel();
                  WalletService.discoveryStatus.value =
                      SeedDiscoveryStatus.idle;
                },
              ),
            Builder(
              builder: (context) {
                final blockchain = context.watch<BlockchainService>();
                return AppShellBottomNavigation(
                  bitcoinBridgeOnly:
                      blockchain.activeStellarViewNetwork == null &&
                      blockchain.activeFamily == ChainFamily.bitcoin,
                  currentTab: controller.currentTab,
                  onTabTap: _selectTab,
                  onPayTap: _openOwlletPay,
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _RecoveryNotice extends StatelessWidget {
  const _RecoveryNotice({required this.onDismiss});

  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: WalletService.discoveryStatus,
    builder: (context, status, _) {
      if (status == SeedDiscoveryStatus.idle) return const SizedBox.shrink();
      final l = AppLocalizations.of(context);
      final paused = status == SeedDiscoveryStatus.paused;
      return Semantics(
        liveRegion: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            children: [
              if (!paused)
                const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(paused ? l.accountRecoveryPaused : l.accountSearch),
              ),
              if (paused)
                TextButton(
                  onPressed: () => WalletService().resumeSeedAccountDiscovery(),
                  child: Text(l.retry),
                ),
              IconButton(
                key: const Key('recovery-notice-dismiss'),
                icon: const Icon(Icons.close, size: 18),
                tooltip: 'Dismiss',
                visualDensity: VisualDensity.compact,
                onPressed: onDismiss,
              ),
            ],
          ),
        ),
      );
    },
  );
}
