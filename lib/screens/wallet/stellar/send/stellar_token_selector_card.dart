import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../constants/app_colors.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/stellar/account.dart';
import '../../../../models/stellar/network.dart';
import '../../../../models/stellar/values.dart';
import '../../../../services/stellar/account/stellar_receive_service.dart';
import '../../../../services/stellar/assets/stellar_pinned_assets.dart';
import '../../../../widgets/token_icon.dart';

/// Matches `SendTokenScreen`'s `ASSET` card (`#13161B`, `#2A333D`, radius 14).
class StellarTokenSelectorCard extends StatelessWidget {
  final StellarNetwork network;
  final bool usdc;
  final IssuedAsset? asset;
  final DepositEvidence? evidence;
  final Color accentColor;
  final ValueChanged<bool> onSelectUsdc;
  final ValueChanged<IssuedAsset?>? onSelectAsset;

  const StellarTokenSelectorCard({
    super.key,
    required this.network,
    required this.usdc,
    this.asset,
    this.evidence,
    this.accentColor = AppColors.accentRed,
    required this.onSelectUsdc,
    this.onSelectAsset,
  });

  IssuedAsset? get _selected => asset ?? (usdc ? pinnedUsdc(network) : null);

  List<({IssuedAsset? asset, String name})> _options() {
    final seen = <IssuedAsset>{};
    final items = <({IssuedAsset? asset, String name})>[
      (asset: null, name: 'Stellar'),
    ];
    for (final m in curatedStellarAssets(network)) {
      seen.add(m.asset);
      items.add((asset: m.asset, name: m.displayName));
    }
    final acct = evidence?.account;
    if (acct is ActiveStellarAccount) {
      for (final b in acct.balances) {
        final a = b.asset;
        if (a is IssuedAsset && seen.add(a)) {
          items.add((asset: a, name: a.code));
        }
      }
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final selected = _selected;
    final symbol = selected?.code ?? 'XLM';
    final netName = network == StellarNetwork.testnet
        ? 'Stellar · ${l.stellarTestnet}'
        : 'Stellar';
    return GestureDetector(
      onTap: () => _openPicker(context, l, netName),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: const Color(0xFF13161B),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFF2A333D)),
        ),
        child: Row(
          children: [
            TokenIcon(
              tokenSymbol: symbol,
              size: 38,
              backgroundColor: AppColors.canvasDark,
              customChainBadgeAsset: selected != null
                  ? 'assets/images/chains/stellar.svg'
                  : null,
            ),
            const SizedBox(width: 12),
            Text(
              symbol,
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${l.networkLabel}: $netName',
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: const Color(0xFF94A3B8),
                ),
              ),
            ),
            const SizedBox(width: 6),
            const Icon(
              Icons.arrow_forward_ios,
              size: 12,
              color: Color(0xFF94A3B8),
            ),
          ],
        ),
      ),
    );
  }

  void _openPicker(BuildContext context, AppLocalizations l, String netName) {
    final options = _options();
    final current = _selected;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.cardDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                l.selectTokenTitle,
                style: GoogleFonts.inter(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 12),
              for (final item in options)
                ListTile(
                  leading: TokenIcon(
                    tokenSymbol: item.asset?.code ?? 'XLM',
                    size: 38,
                    backgroundColor: AppColors.canvasDark,
                    customChainBadgeAsset: item.asset != null
                        ? 'assets/images/chains/stellar.svg'
                        : null,
                  ),
                  title: Text(
                    item.name,
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                  subtitle: Text(
                    '${item.asset?.code ?? 'XLM'} · $netName',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: Colors.white54,
                    ),
                  ),
                  trailing: current == item.asset
                      ? Icon(Icons.check_rounded, color: accentColor)
                      : null,
                  onTap: () {
                    Navigator.pop(sheet);
                    if (onSelectAsset != null) {
                      onSelectAsset!(item.asset);
                    } else {
                      onSelectUsdc(item.asset == pinnedUsdc(network));
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
