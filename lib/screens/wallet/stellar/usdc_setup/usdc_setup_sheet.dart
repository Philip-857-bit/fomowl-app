import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../constants/app_colors.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/stellar/values.dart';
import '../../../../services/stellar/account/stellar_receive_service.dart';
import '../../../../services/stellar/assets/stellar_pinned_assets.dart';
import '../../../../services/stellar/assets/stellar_trustline_policy.dart';
import '../../../../services/stellar/transfers/stellar_testnet_session.dart';
import '../../../../theme/app_chain_theme.dart';
import '../../widgets/send/send_primary_button.dart';
import '../review/stellar_confirmation.dart';
import '../widgets/block_reason_banner.dart';
import '../widgets/network_badge.dart';
import '../widgets/stellar_ltr_text.dart';
import 'usdc_setup_view_model.dart';

Future<void> showUsdcSetup(
  BuildContext context,
  ReceiveTarget target,
  DepositEvidence evidence,
  bool Function() current,
) => showStellarAssetSetup(
  context,
  target,
  evidence,
  current,
  asset: pinnedUsdc(target.network),
);

Future<void> showUsdcRemoval(
  BuildContext context,
  ReceiveTarget target,
  DepositEvidence evidence,
  bool Function() current,
) => showStellarAssetRemoval(
  context,
  target,
  evidence,
  current,
  asset: pinnedUsdc(target.network),
);

Future<void> showStellarAssetSetup(
  BuildContext context,
  ReceiveTarget target,
  DepositEvidence evidence,
  bool Function() current, {
  required IssuedAsset asset,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  backgroundColor: AppColors.cardDark,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
  ),
  builder: (_) => _SetupSheet(target, evidence, current, asset: asset),
);

Future<void> showStellarAssetRemoval(
  BuildContext context,
  ReceiveTarget target,
  DepositEvidence evidence,
  bool Function() current, {
  required IssuedAsset asset,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  backgroundColor: AppColors.cardDark,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
  ),
  builder: (_) =>
      _SetupSheet(target, evidence, current, asset: asset, remove: true),
);

class _SetupSheet extends StatefulWidget {
  final ReceiveTarget target;
  final DepositEvidence evidence;
  final bool Function() current;
  final IssuedAsset asset;
  final bool remove;
  const _SetupSheet(
    this.target,
    this.evidence,
    this.current, {
    required this.asset,
    this.remove = false,
  });
  @override
  State<_SetupSheet> createState() => _SetupState();
}

class _SetupState extends State<_SetupSheet> {
  late final Timer _timer;
  StellarTransferSession? session;
  bool busy = false, submitted = false, failed = false;

  Future<void> _submit() async {
    if (busy || submitted || !widget.current()) return;
    setState(() {
      busy = true;
      failed = false;
    });
    final active = session = StellarTransferSession(
      widget.target,
      () => mounted && widget.current(),
    );
    var reviews = 0;
    try {
      confirm(review, ledger) async {
        if (!mounted || !widget.current()) return false;
        return confirmStellarReview(
          context,
          review,
          ledger,
          changed: reviews++ > 0,
        );
      }

      final result = widget.remove
          ? await active.removeAsset(context, widget.asset, confirm)
          : await active.addAsset(context, widget.asset, confirm);
      submitted = result != null;
    } catch (_) {
      failed = true;
    } finally {
      active.dispose();
      session = null;
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      final valid = widget.remove
          ? removalPreview(
                  widget.target,
                  widget.evidence,
                  DateTime.now(),
                  asset: widget.asset,
                ) !=
                null
          : setupPreview(
                  widget.target,
                  widget.evidence,
                  DateTime.now(),
                  asset: widget.asset,
                ) !=
                null;
      if (!widget.current() || !valid) {
        timer.cancel();
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    session?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final chain = AppChainTheme.forNetworkKeyInContext(
      context,
      widget.target.network.networkKey,
    );
    final now = DateTime.now();
    final code = widget.asset.code;
    final preview = !widget.remove && widget.current()
        ? setupPreview(widget.target, widget.evidence, now, asset: widget.asset)
        : null;
    final removal = widget.remove && widget.current()
        ? removalPreview(
            widget.target,
            widget.evidence,
            now,
            asset: widget.asset,
          )
        : null;
    Widget line(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: GoogleFonts.outfit(fontSize: 13, color: Colors.white60),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: StellarLtrText(
              value,
              style: GoogleFonts.outfit(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
    Widget card(List<Widget> children) => Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.remove ? 'Disable $code' : 'Enable $code',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                CloseButton(onPressed: () => Navigator.pop(context)),
              ],
            ),
            if (submitted)
              Text(l.stellarSubmitted)
            else if (failed)
              BlockReasonBanner(l.stellarCheckHistory)
            else if (widget.remove) ...[
              if (removal == null)
                BlockReasonBanner(l.stellarUnknown)
              else ...[
                NetworkBadge(widget.target.network),
                const SizedBox(height: 16),
                card([
                  Text(
                    l.stellarIssuer,
                    style: GoogleFonts.outfit(
                      fontSize: 12,
                      color: Colors.white54,
                    ),
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    removal.issuer,
                    textDirection: TextDirection.ltr,
                    style: GoogleFonts.robotoMono(
                      fontSize: 12,
                      color: Colors.white,
                    ),
                  ),
                  Divider(
                    height: 18,
                    color: Colors.white.withValues(alpha: 0.1),
                  ),
                  line(
                    l.stellarLimit,
                    stellarAmount(
                      BigInt.zero,
                      l.transactionUnavailable,
                      unit: code,
                    ),
                  ),
                  line(
                    l.stellarReserve,
                    '+${stellarAmount(removal.reclaimedReserve, l.transactionUnavailable)}',
                  ),
                  line(
                    l.stellarFee,
                    stellarAmount(removal.fee, l.transactionUnavailable),
                  ),
                  if (removal.shortfall != null)
                    line(
                      l.stellarShortfall,
                      stellarAmount(
                        removal.shortfall,
                        l.transactionUnavailable,
                      ),
                    ),
                ]),
                if (removal.block != null) ...[
                  const SizedBox(height: 16),
                  BlockReasonBanner(switch (removal.block!) {
                    TrustlineBlock.balance =>
                      'Your $code balance must be 0 before disabling $code.',
                    TrustlineBlock.liabilities =>
                      'Cancel any open $code orders before disabling $code.',
                    TrustlineBlock.insufficientXlm => l.stellarShortfall,
                    _ => l.stellarUnknown,
                  }),
                ] else ...[
                  const SizedBox(height: 16),
                  SendPrimaryButton(
                    label: 'Disable $code',
                    isLoading: busy,
                    gradient: chain.buttonGradient,
                    shadowColor: chain.accentColor,
                    onPressed: _submit,
                  ),
                ],
              ],
            ] else if (preview == null || preview.state != SetupState.absent)
              BlockReasonBanner(l.stellarUnknown)
            else ...[
              NetworkBadge(widget.target.network),
              const SizedBox(height: 16),
              Text(
                'Enable $code to hold and receive it on Stellar. A small XLM minimum balance stays in your wallet while $code is enabled.',
                style: GoogleFonts.outfit(fontSize: 13, color: Colors.white70),
              ),
              if (preview.clawbackEnabled) ...[
                const SizedBox(height: 12),
                BlockReasonBanner(
                  'Issuer notice: $code supports clawback and issuer controls per issuer policy.',
                ),
              ],
              const SizedBox(height: 16),
              card([
                Text(
                  l.stellarIssuer,
                  style: GoogleFonts.outfit(
                    fontSize: 12,
                    color: Colors.white54,
                  ),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  preview.issuer,
                  textDirection: TextDirection.ltr,
                  style: GoogleFonts.robotoMono(
                    fontSize: 12,
                    color: Colors.white,
                  ),
                ),
                Divider(height: 18, color: Colors.white.withValues(alpha: 0.1)),
                line(l.stellarLimit, 'Unlimited'),
                line(
                  l.stellarReserve,
                  stellarAmount(preview.reserve, l.transactionUnavailable),
                ),
                line(
                  l.stellarFee,
                  stellarAmount(preview.fee, l.transactionUnavailable),
                ),
                if (preview.shortfall != null)
                  line(
                    l.stellarShortfall,
                    stellarAmount(preview.shortfall, l.transactionUnavailable),
                  ),
              ]),
              if (preview.shortfall == null) ...[
                const SizedBox(height: 16),
                SendPrimaryButton(
                  label: 'Enable $code',
                  isLoading: busy,
                  gradient: chain.buttonGradient,
                  shadowColor: chain.accentColor,
                  onPressed: _submit,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
