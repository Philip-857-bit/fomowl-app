import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../constants/app_colors.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/stellar/account.dart';
import '../../../../models/stellar/network.dart';
import '../../../../models/stellar/values.dart';
import '../../../../services/stellar/account/stellar_activation.dart';
import '../../../../services/stellar/account/stellar_receive_service.dart';
import '../../../../services/stellar/assets/stellar_pinned_assets.dart';
import '../../../../theme/app_chain_theme.dart';
import '../../../../widgets/token_icon.dart';
import '../../widgets/receive/address_display_card.dart';
import '../../widgets/receive/qr_code_card.dart';
import '../../widgets/receive/receive_action_buttons.dart';
import '../../widgets/receive/receive_warning_banner.dart';
import '../usdc_setup/usdc_setup_sheet.dart';
import '../usdc_setup/usdc_setup_view_model.dart';
import '../widgets/stellar_ltr_text.dart';
import 'stellar_receive_view_model.dart';

/// Matches Owllet's `ReceiveTokenScreen` layout verbatim, with an inline
/// XLM / USDC / EURC / PYUSD / held-asset selector and plain-language banners.
class StellarReceiveContent extends StatefulWidget {
  final ReceiveTarget target;
  final bool Function()? current;
  final DepositEvidence? evidence;
  final bool checked, busy;
  final bool initialUsdc;
  final IssuedAsset? initialAsset;
  final VoidCallback onRefresh, onCopy;
  final ValueChanged<Rect> onShare;

  const StellarReceiveContent({
    super.key,
    required this.target,
    this.current,
    required this.checked,
    required this.busy,
    required this.evidence,
    required this.onRefresh,
    required this.onCopy,
    required this.onShare,
    this.initialUsdc = false,
    this.initialAsset,
  });

  @override
  State<StellarReceiveContent> createState() => _StellarReceiveContentState();
}

class _StellarReceiveContentState extends State<StellarReceiveContent> {
  IssuedAsset? _selectedAsset;

  IssuedAsset? _initialFor(StellarReceiveContent w) =>
      w.initialAsset ?? (w.initialUsdc ? pinnedUsdc(w.target.network) : null);

  @override
  void initState() {
    super.initState();
    _selectedAsset = _initialFor(widget);
  }

  @override
  void didUpdateWidget(covariant StellarReceiveContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialUsdc != widget.initialUsdc ||
        oldWidget.initialAsset != widget.initialAsset) {
      _selectedAsset = _initialFor(widget);
    }
  }

  List<({IssuedAsset? asset, String name})> _choices() {
    final seen = <IssuedAsset>{};
    final items = <({IssuedAsset? asset, String name})>[
      (asset: null, name: 'Stellar'),
    ];
    for (final m in curatedStellarAssets(widget.target.network)) {
      seen.add(m.asset);
      items.add((asset: m.asset, name: m.displayName));
    }
    final acct = widget.evidence?.account;
    if (acct is ActiveStellarAccount) {
      for (final b in acct.balances) {
        final asset = b.asset;
        if (asset is IssuedAsset && seen.add(asset)) {
          items.add((asset: asset, name: asset.code));
        }
      }
    }
    return items;
  }

  Future<void> _pickAsset(String netName, Color accentColor) async {
    final choices = _choices();
    final picked = await showModalBottomSheet<({IssuedAsset? asset})>(
      context: context,
      backgroundColor: AppColors.cardDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheet) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppLocalizations.of(sheet).selectTokenTitle,
                style: GoogleFonts.outfit(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              for (final item in choices)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _AssetOption(
                    symbol: item.asset?.code ?? 'XLM',
                    name: item.name,
                    network: netName,
                    badgeAsset: item.asset == null
                        ? null
                        : 'assets/images/chains/stellar.svg',
                    selected: _selectedAsset == item.asset,
                    accentColor: accentColor,
                    onTap: () => Navigator.pop(sheet, (asset: item.asset)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted && picked.asset != _selectedAsset) {
      setState(() => _selectedAsset = picked.asset);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final now = DateTime.now();
    final target = widget.target;
    final evidence = widget.evidence;
    final model = StellarReceiveViewModel.from(target, evidence, now);
    final minimum = model.minimum;
    final chain = AppChainTheme.forNetworkKeyInContext(
      context,
      target.network.networkKey,
    );
    final selected = _selectedAsset;
    final symbol = selected?.code ?? 'XLM';
    final setup = selected == null
        ? null
        : setupPreview(target, evidence, now, asset: selected);
    final removal = selected == null || widget.current == null
        ? null
        : removalPreview(target, evidence, now, asset: selected);
    final netName = target.network == StellarNetwork.testnet
        ? 'Stellar ${l.stellarTestnet}'
        : 'Stellar';
    final readyForSelected =
        selected == null || setup?.state == SetupState.ready;
    final bannerMessage = selected != null && !readyForSelected
        ? switch (setup?.state) {
            SetupState.pending => 'Waiting for $symbol approval.',
            SetupState.full => '$symbol balance limit reached.',
            _ =>
              'Enable $symbol first before receiving $symbol at this address.',
          }
        : (widget.checked && model.activation == ActivationState.unactivated)
        ? l.stellarFirst
        : l.stellarNoMemo;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l.selectTokenAndNetwork,
                style: GoogleFonts.outfit(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 1,
                  color: Colors.white.withValues(alpha: 0.5),
                ),
              ),
              const SizedBox(height: 10),
              GestureDetector(
                onTap: () => _pickAsset(netName, chain.accentColor),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.cardDark,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                  child: Row(
                    children: [
                      TokenIcon(
                        tokenSymbol: symbol,
                        size: 38,
                        customChainBadgeAsset: selected != null
                            ? 'assets/images/chains/stellar.svg'
                            : null,
                      ),
                      const SizedBox(width: 12),
                      Text(
                        symbol,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.outfit(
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
                          style: GoogleFonts.outfit(
                            fontSize: 13,
                            color: Colors.white.withValues(alpha: 0.72),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(
                        Icons.arrow_forward_ios,
                        size: 12,
                        color: Colors.white.withValues(alpha: 0.5),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: ReceiveWarningBanner(
            message: bannerMessage,
            icon: Icons.warning_amber_rounded,
            iconColor: chain.accentColor,
            borderColor: chain.accentColor,
          ),
        ),
        const SizedBox(height: 32),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: QrCodeCard(data: target.address),
          ),
        ),
        const SizedBox(height: 32),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40),
          child: AddressDisplayCard(
            value: target.address,
            isInterTransfer: false,
            onCopy: widget.onCopy,
            copyLabel: l.stellarCopy,
            accentColor: chain.accentColor,
          ),
        ),
        const SizedBox(height: 32),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            children: [
              Builder(
                builder: (ctx) => ReceiveActionButtons(
                  copyLabel: l.stellarCopy,
                  shareLabel: l.stellarShare,
                  primaryGradient: chain.buttonGradient,
                  onCopy: widget.onCopy,
                  onShare: () {
                    final box = ctx.findRenderObject()! as RenderBox;
                    widget.onShare(box.localToGlobal(Offset.zero) & box.size);
                  },
                ),
              ),
              if (widget.checked &&
                  model.activation == ActivationState.unactivated &&
                  minimum != null) ...[
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 6,
                  children: [
                    Text(
                      '${l.stellarMinimum}:',
                      style: GoogleFonts.outfit(
                        fontSize: 12,
                        color: Colors.white60,
                      ),
                    ),
                    StellarLtrText(
                      stellarAmount(minimum, l.transactionUnavailable),
                      style: GoogleFonts.outfit(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ],
              if (widget.checked &&
                  model.activation == ActivationState.activationUnknown) ...[
                const SizedBox(height: 16),
                ReceiveWarningBanner(
                  message: l.stellarUnknown,
                  icon: Icons.info_outline,
                  iconColor: Colors.white70,
                  borderColor: Colors.white24,
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: widget.busy ? null : widget.onRefresh,
                  icon: widget.busy
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          Icons.refresh_rounded,
                          size: 16,
                          color: chain.accentColor,
                        ),
                  label: Text(
                    l.stellarCheck,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.outfit(
                      color: Colors.white70,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
              if (selected != null &&
                  setup?.state == SetupState.absent &&
                  widget.current != null) ...[
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      backgroundColor: AppColors.cardDark,
                      foregroundColor: Colors.white,
                      side: BorderSide(
                        color: chain.accentColor.withValues(alpha: 0.4),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () {
                      if (widget.current!()) {
                        showStellarAssetSetup(
                          context,
                          target,
                          evidence!,
                          widget.current!,
                          asset: selected,
                        );
                      }
                    },
                    child: Text(
                      'Enable $symbol',
                      style: GoogleFonts.outfit(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
              if (selected != null &&
                  removal != null &&
                  removal.block == null &&
                  widget.current != null) ...[
                const SizedBox(height: 10),
                TextButton(
                  onPressed: () {
                    if (widget.current!()) {
                      showStellarAssetRemoval(
                        context,
                        target,
                        evidence!,
                        widget.current!,
                        asset: selected,
                      );
                    }
                  },
                  child: Text(
                    'Disable $symbol',
                    style: GoogleFonts.outfit(
                      color: Colors.white60,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _AssetOption extends StatelessWidget {
  final String symbol, name, network;
  final String? badgeAsset;
  final bool selected;
  final Color accentColor;
  final VoidCallback onTap;

  const _AssetOption({
    required this.symbol,
    required this.name,
    required this.network,
    this.badgeAsset,
    required this.selected,
    required this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white.withValues(alpha: selected ? 0.08 : 0.03),
    borderRadius: BorderRadius.circular(14),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            TokenIcon(
              tokenSymbol: symbol,
              size: 34,
              customChainBadgeAsset: badgeAsset,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    symbol,
                    style: GoogleFonts.outfit(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '$name · $network',
                    style: GoogleFonts.outfit(
                      color: Colors.white60,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            if (selected)
              Icon(Icons.check_circle_rounded, color: accentColor, size: 20),
          ],
        ),
      ),
    ),
  );
}
