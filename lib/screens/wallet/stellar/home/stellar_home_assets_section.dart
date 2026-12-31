import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../constants/app_colors.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/stellar/network.dart';
import '../../../../models/stellar/values.dart';
import '../../../../services/stellar/account/stellar_activation.dart';
import '../../../../services/stellar/account/stellar_home_balance_service.dart';
import '../../../../services/stellar/assets/stellar_pinned_assets.dart';
import '../../../../utils/value_formatter.dart';
import '../../../../widgets/token_icon.dart';
import '../widgets/stellar_ltr_text.dart';
import 'stellar_asset_detail_screen.dart';

/// Displays Stellar XLM and USDC rows using Owllet's existing HomeTokenListItem
/// visual design without mixing Stellar into legacy chain maps or caches.
class StellarHomeAssetsSection extends StatelessWidget {
  final StellarHomeSnapshot? snapshot;
  final Future<void> Function()? onRefresh;

  const StellarHomeAssetsSection({
    super.key,
    required this.snapshot,
    this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final s = snapshot;
    if (s == null) return const SizedBox.shrink();
    final l = AppLocalizations.of(context);
    final isTestnet = s.target.network == StellarNetwork.testnet;
    final badge = isTestnet ? l.stellarTestnet.toUpperCase() : null;
    final xlmSubtitle = switch (s.activation) {
      ActivationState.active when s.xlmBalanceStroops != null => stellarAmount(
        s.xlmBalanceStroops,
        l.transactionUnavailable,
      ),
      ActivationState.unactivated => '0 XLM',
      _ => l.transactionUnavailable,
    };
    final usdcAsset = pinnedUsdc(s.target.network);
    final heldByAsset = <IssuedAsset, StellarHeldAsset>{
      for (final item in s.issuedAssets) item.asset: item,
    };
    final seenAssets = <IssuedAsset>{};

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _StellarRow(
          symbol: 'XLM',
          name: 'Stellar',
          badge: badge,
          isTestnet: isTestnet,
          subtitle: xlmSubtitle,
          usdValue: s.xlmValueUsd,
          change24h: s.xlmChange24h,
          onTap: () => _open(context, s, isUsdc: false),
        ),
        for (final meta in curatedStellarAssets(s.target.network)) ...[
          if (seenAssets.add(meta.asset))
            _StellarRow(
              symbol: meta.asset.code,
              name: meta.displayName,
              badge: badge,
              isTestnet: isTestnet,
              subtitle: heldByAsset[meta.asset] != null
                  ? stellarAmount(
                      heldByAsset[meta.asset]!.balanceStroops,
                      l.transactionUnavailable,
                      unit: meta.asset.code,
                    )
                  : '0 ${meta.asset.code}',
              usdValue:
                  heldByAsset[meta.asset]?.valueUsd ??
                  (s.unavailable ? null : 0.0),
              change24h:
                  heldByAsset[meta.asset]?.change24h ??
                  (meta.asset == usdcAsset ? s.usdcChange24h : null),
              onTap: () => _open(
                context,
                s,
                isUsdc: meta.asset == usdcAsset,
                issuedAsset: meta.asset,
              ),
            ),
        ],
        for (final item in s.issuedAssets)
          if (seenAssets.add(item.asset))
            _StellarRow(
              symbol: item.asset.code,
              name: item.displayName,
              badge: badge,
              isTestnet: isTestnet,
              subtitle: stellarAmount(
                item.balanceStroops,
                l.transactionUnavailable,
                unit: item.asset.code,
              ),
              usdValue: item.valueUsd,
              change24h: item.change24h,
              onTap: () => _open(
                context,
                s,
                isUsdc: item.asset == usdcAsset,
                issuedAsset: item.asset,
              ),
            ),
      ],
    );
  }

  Future<void> _open(
    BuildContext context,
    StellarHomeSnapshot s, {
    required bool isUsdc,
    IssuedAsset? issuedAsset,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => StellarAssetDetailScreen(
          target: s.target,
          isUsdc: isUsdc,
          issuedAsset: issuedAsset,
          initialSnapshot: s,
        ),
      ),
    );
    await onRefresh?.call();
  }
}

class _StellarRow extends StatelessWidget {
  final String symbol;
  final String name;
  final String? badge;
  final bool isTestnet;
  final String subtitle;
  final double? usdValue;
  final double? change24h;
  final VoidCallback onTap;

  const _StellarRow({
    required this.symbol,
    required this.name,
    this.badge,
    required this.isTestnet,
    required this.subtitle,
    required this.usdValue,
    required this.change24h,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final change = change24h;
    final positive = change != null && change >= 0;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        constraints: const BoxConstraints(minHeight: 68),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        color: Colors.transparent,
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: const BoxDecoration(
                color: AppColors.canvasDark,
                shape: BoxShape.circle,
              ),
              child: TokenIcon(
                tokenSymbol: symbol,
                size: 40,
                backgroundColor: AppColors.canvasDark,
                customChainBadgeAsset: symbol != 'XLM'
                    ? 'assets/images/chains/stellar.svg'
                    : null,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          name.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.25,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      if (badge != null) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color:
                                (isTestnet
                                        ? AppColors.warning
                                        : const Color(0xFF14B6E7))
                                    .withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            badge!,
                            style: GoogleFonts.inter(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: isTestnet
                                  ? AppColors.warning
                                  : const Color(0xFF14B6E7),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                      color: const Color(0xFF9CA3AF),
                    ),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  usdValue == null
                      ? '--'
                      : ValueFormatter.formatCurrencyWithGrouping(
                          Decimal.parse(usdValue!.toStringAsFixed(6)),
                        ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  change == null
                      ? '--'
                      : '${positive ? '+' : ''}${change.toStringAsFixed(2)}%',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: change == null
                        ? const Color(0xFF9CA3AF)
                        : positive
                        ? const Color(0xFF2EBD6B)
                        : const Color(0xFFEA2A33),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
