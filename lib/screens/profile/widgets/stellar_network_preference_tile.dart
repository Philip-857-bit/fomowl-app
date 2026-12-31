import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../models/wallet_account.dart';
import '../../../services/blockchain_service.dart';
import '../../../services/runtime_config_service.dart';
import '../../../services/wallet_service.dart';
import '../../../theme/app_chain_theme.dart';
import 'settings_item_tile.dart';

class StellarNetworkPreferenceTile extends StatefulWidget {
  final WalletOrigin origin;
  final WalletService wallet;
  const StellarNetworkPreferenceTile({
    super.key,
    required this.origin,
    required this.wallet,
  });

  @override
  State<StellarNetworkPreferenceTile> createState() =>
      _StellarNetworkPreferenceTileState();
}

class _StellarNetworkPreferenceTileState
    extends State<StellarNetworkPreferenceTile> {
  bool _busy = false;

  Future<void> _toggle(BlockchainService blockchain, bool enabled) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await blockchain.setStellarNetworkEnabled(enabled);
      if (enabled) {
        unawaited(widget.wallet.ensureActiveStellar());
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final policy = RuntimeConfigService.instance.stellarPolicy?.policy;
    final stellarAllowed =
        policy == null ||
        (policy.stellarEnabled && !policy.stellarEmergencyShutdown);
    if (widget.origin != WalletOrigin.derived || !stellarAllowed) {
      return const SizedBox.shrink();
    }
    final blockchain = context.watch<BlockchainService>();
    final chain = context.chainTheme;
    final enabled = blockchain.stellarNetworkEnabled;
    return SettingsItemTile(
      icon: Icons.auto_awesome_rounded,
      title: 'Stellar',
      subtitle: 'XLM and Stellar assets',
      onTap: _busy ? null : () => _toggle(blockchain, !enabled),
      trailing: Switch(
        key: const Key('stellar-network-preference'),
        value: enabled,
        activeThumbColor: chain.accentColor,
        activeTrackColor: chain.accentColor.withValues(alpha: 0.3),
        inactiveThumbColor: Colors.white38,
        inactiveTrackColor: Colors.white12,
        onChanged: _busy ? null : (value) => _toggle(blockchain, value),
      ),
    );
  }
}
