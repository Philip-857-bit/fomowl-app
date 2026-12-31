import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../../../../models/stellar/account.dart';
import '../../../../models/stellar/network.dart';
import '../../../../models/stellar/values.dart';
import '../../../../models/token.dart';
import '../../../../services/blockchain_service.dart';
import '../../../../services/stellar/account/stellar_home_balance_service.dart';
import '../../../../services/stellar/assets/stellar_pinned_assets.dart';
import '../../../../utils/toast_utils.dart';
import '../../helpers/token_management_query_helper.dart';
import '../../widgets/token_management/managed_token_tile.dart';
import '../usdc_setup/usdc_setup_sheet.dart';

/// Stellar asset rows rendered inside Owllet's existing `TokenManagementScreen`,
/// reusing `ManagedTokenTile` so users can enable/disable USDC, EURC, PYUSD,
/// and inspect any held issued Stellar token without leaving Token Management.
class StellarManagedAssetsSection extends StatefulWidget {
  final String query;
  final StellarHomeSnapshot? initialSnapshot;
  final Widget? emptyPlaceholder;
  final bool showSectionHeader;

  const StellarManagedAssetsSection({
    super.key,
    required this.query,
    this.initialSnapshot,
    this.emptyPlaceholder,
    this.showSectionHeader = true,
  });

  @override
  State<StellarManagedAssetsSection> createState() =>
      _StellarManagedAssetsSectionState();
}

class _StellarManagedAssetsSectionState
    extends State<StellarManagedAssetsSection> {
  final _service = StellarHomeBalanceService();
  StellarHomeSnapshot? _snapshot;
  String? _loadedWallet;

  @override
  void initState() {
    super.initState();
    _snapshot = widget.initialSnapshot;
    if (_snapshot == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
  }

  @override
  void dispose() {
    _service.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final blockchain = context.read<BlockchainService>();
    final wallet = blockchain.activeWalletAddress;
    if (wallet.isEmpty) return;
    _loadedWallet = wallet;
    final preferred = blockchain.activeStellarViewNetwork;
    final targets = await _service.choices(wallet);
    if (!mounted || wallet != _loadedWallet) return;
    final target = preferred != null
        ? targets.where((t) => t.network == preferred).firstOrNull ??
              targets.firstOrNull
        : targets.firstOrNull;
    final next = target == null ? null : await _service.loadTarget(target);
    if (!mounted || wallet != _loadedWallet) return;
    setState(() => _snapshot = next);
  }

  bool _current() {
    final s = _snapshot;
    if (!mounted || s == null) return false;
    return _service.isCurrent(
      s.target,
      context.read<BlockchainService>().activeWalletAddress,
    );
  }

  Future<void> _handleToggle(
    StellarHomeSnapshot s,
    IssuedAsset asset,
    BigInt balanceStroops,
    bool enable,
  ) async {
    final evidence = s.evidence;
    if (evidence == null || !_current()) {
      ToastUtils.showInfo('Refresh your Stellar account first.');
      return;
    }
    if (enable) {
      await showStellarAssetSetup(
        context,
        s.target,
        evidence,
        _current,
        asset: asset,
      );
    } else if (balanceStroops > BigInt.zero) {
      ToastUtils.showInfo(
        'Send out your ${asset.code} balance before disabling it.',
      );
      return;
    } else {
      await showStellarAssetRemoval(
        context,
        s.target,
        evidence,
        _current,
        asset: asset,
      );
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _snapshot;
    if (s == null) return widget.emptyPlaceholder ?? const SizedBox.shrink();
    final q = widget.query.trim().toLowerCase();
    final netLabel = s.target.network == StellarNetwork.testnet
        ? 'Stellar Testnet'
        : 'Stellar';
    final heldByAsset = <IssuedAsset, StellarHeldAsset>{
      for (final h in s.issuedAssets) h.asset: h,
    };
    final rows = <_ManagedEntry>[
      (
        asset: null,
        token: Token(
          symbol: 'XLM',
          name: 'Stellar',
          balance: (s.xlmBalanceStroops ?? BigInt.zero).toDouble() / 1e7,
          valueUsd: s.xlmValueUsd ?? 0,
          changePercent24h: s.xlmChange24h ?? 0,
          decimals: 7,
          networkKey: s.target.network.networkKey,
        ),
        enabled: true,
        native: true,
        verified: true,
        balanceStroops: s.xlmBalanceStroops ?? BigInt.zero,
        trustLabel: null,
      ),
    ];
    final seen = <IssuedAsset>{};
    for (final meta in curatedStellarAssets(s.target.network)) {
      seen.add(meta.asset);
      final held = heldByAsset[meta.asset];
      rows.add((
        asset: meta.asset,
        token: Token(
          symbol: meta.asset.code,
          name: meta.displayName,
          contractAddress: meta.asset.issuer,
          balance: (held?.balanceStroops ?? BigInt.zero).toDouble() / 1e7,
          valueUsd: held?.valueUsd ?? 0,
          changePercent24h: held?.change24h ?? 0,
          decimals: 7,
          networkKey: s.target.network.networkKey,
        ),
        enabled: held != null,
        native: false,
        verified: true,
        balanceStroops: held?.balanceStroops ?? BigInt.zero,
        trustLabel: meta.clawbackEnabled ? 'Verified · Clawback' : 'Verified',
      ));
    }
    final acct = s.evidence?.account;
    if (acct is ActiveStellarAccount) {
      for (final held in s.issuedAssets) {
        if (!seen.add(held.asset)) continue;
        rows.add((
          asset: held.asset,
          token: Token(
            symbol: held.asset.code,
            name: held.displayName,
            contractAddress: held.asset.issuer,
            balance: held.balanceStroops.toDouble() / 1e7,
            valueUsd: held.valueUsd ?? 0,
            changePercent24h: held.change24h ?? 0,
            decimals: 7,
            networkKey: s.target.network.networkKey,
          ),
          enabled: true,
          native: false,
          verified: held.verified,
          balanceStroops: held.balanceStroops,
          trustLabel: held.verified ? null : 'Unverified',
        ));
      }
    }
    final filtered = q.isEmpty
        ? rows
        : rows
              .where(
                (r) =>
                    r.token.symbol.toLowerCase().contains(q) ||
                    r.token.name.toLowerCase().contains(q) ||
                    (r.asset?.issuer.toLowerCase().contains(q) ?? false) ||
                    'stellar'.contains(q),
              )
              .toList();
    final customParsed = TokenManagementQueryHelper.parseStellarAssetQuery(
      widget.query,
    );
    if (customParsed != null) {
      final customAsset = IssuedAsset(customParsed.code, customParsed.issuer);
      if (!rows.any((r) => r.asset == customAsset)) {
        filtered.add((
          asset: customAsset,
          token: Token(
            symbol: customAsset.code,
            name: customAsset.code,
            contractAddress: customAsset.issuer,
            balance: 0,
            valueUsd: 0,
            changePercent24h: 0,
            decimals: 7,
            networkKey: s.target.network.networkKey,
          ),
          enabled: false,
          native: false,
          verified: false,
          balanceStroops: BigInt.zero,
          trustLabel: 'Custom',
        ));
      }
    }
    if (filtered.isEmpty) {
      return widget.emptyPlaceholder ?? const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.showSectionHeader)
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 12, 0, 8),
            child: Text(
              netLabel,
              style: GoogleFonts.outfit(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white54,
              ),
            ),
          ),
        for (final row in filtered)
          ManagedTokenTile(
            key: ValueKey(
              'stellar-${row.asset?.code ?? 'XLM'}-${row.asset?.issuer ?? 'native'}',
            ),
            token: row.token,
            isEnabled: row.enabled,
            isNative: row.native,
            isVerified: row.verified,
            trustLabel: row.trustLabel,
            isSuspicious: !row.native && !row.verified,
            onToggleChanged: row.asset == null
                ? null
                : (value) =>
                      _handleToggle(s, row.asset!, row.balanceStroops, value),
          ),
      ],
    );
  }
}

typedef _ManagedEntry = ({
  IssuedAsset? asset,
  Token token,
  bool enabled,
  bool native,
  bool verified,
  BigInt balanceStroops,
  String? trustLabel,
});
