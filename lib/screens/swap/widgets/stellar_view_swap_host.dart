import 'dart:async';
import 'package:flutter/material.dart';
import '../../../constants/app_colors.dart';
import '../../../models/stellar/network.dart';
import '../../../services/stellar/account/stellar_home_balance_service.dart';
import '../logic/stellar_swap_adapter.dart';

/// Resolves [StellarSwapLaunchContext] automatically whenever the shell Swap
/// tab is rendered while [BlockchainService.activeStellarViewNetwork] is active.
class StellarViewSwapHost extends StatefulWidget {
  const StellarViewSwapHost({
    super.key,
    required this.network,
    required this.walletAddress,
    required this.builder,
  });

  final StellarNetwork network;
  final String walletAddress;
  final Widget Function(StellarSwapLaunchContext context) builder;

  @override
  State<StellarViewSwapHost> createState() => _StellarViewSwapHostState();
}

class _StellarViewSwapHostState extends State<StellarViewSwapHost> {
  final StellarHomeBalanceService _balanceService = StellarHomeBalanceService();
  StellarSwapLaunchContext? _launchContext;
  bool _loading = true;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_resolve());
  }

  @override
  void didUpdateWidget(covariant StellarViewSwapHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.network != widget.network ||
        oldWidget.walletAddress.toLowerCase() !=
            widget.walletAddress.toLowerCase()) {
      unawaited(_resolve());
    }
  }

  @override
  void dispose() {
    _balanceService.dispose();
    super.dispose();
  }

  Future<void> _resolve() async {
    final generation = ++_loadGeneration;
    final wallet = widget.walletAddress.trim();
    if (wallet.isEmpty) {
      if (!mounted) return;
      setState(() {
        _launchContext = null;
        _loading = false;
      });
      return;
    }
    if (mounted && _launchContext == null) {
      setState(() => _loading = true);
    }
    final targets = await _balanceService.choices(wallet);
    if (!mounted || generation != _loadGeneration) return;
    final target = targets
        .where((t) => t.network == widget.network)
        .firstOrNull;
    if (target == null) {
      setState(() {
        _launchContext = null;
        _loading = false;
      });
      return;
    }
    // Publish immediate context so Swap + Bridge render with Stellar tokens
    // right away, then hydrate with live on-chain balances.
    bool isCurrent() =>
        mounted &&
        generation == _loadGeneration &&
        _balanceService.isCurrent(target, wallet);
    setState(() {
      _launchContext = StellarSwapLaunchContext(
        target: target,
        evidence: null,
        current: isCurrent,
      );
      _loading = false;
    });
    final snapshot = await _balanceService.loadTarget(target);
    if (!mounted || generation != _loadGeneration || snapshot == null) return;
    setState(() {
      _launchContext = StellarSwapLaunchContext(
        target: snapshot.target,
        evidence: snapshot.evidence,
        current: isCurrent,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final launch = _launchContext;
    if (launch != null) {
      return widget.builder(launch);
    }
    return Scaffold(
      backgroundColor: AppColors.canvasDark,
      body: Center(
        child: _loading
            ? const CircularProgressIndicator(strokeWidth: 2)
            : const Text(
                'Stellar wallet unavailable for this account.',
                style: TextStyle(color: Colors.white70),
              ),
      ),
    );
  }
}
