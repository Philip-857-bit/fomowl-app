import '../usdc_setup/usdc_setup_sheet.dart';
import '../usdc_setup/usdc_setup_view_model.dart';
import 'package:flutter/material.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../services/stellar/account/stellar_activation.dart';
import '../../../../services/stellar/account/stellar_receive_service.dart';
import '../../widgets/receive/address_display_card.dart';
import '../../widgets/receive/qr_code_card.dart';
import '../../widgets/receive/receive_action_buttons.dart';
import '../../widgets/receive/receive_warning_banner.dart';
import '../widgets/address_chunks.dart';
import '../widgets/block_reason_banner.dart';
import '../widgets/network_badge.dart';
import '../widgets/stellar_ltr_text.dart';
import 'stellar_receive_view_model.dart';

class StellarReceiveContent extends StatelessWidget {
  final ReceiveTarget target;
  final bool Function()? current;
  final DepositEvidence? evidence;
  final bool checked, busy;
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
  });
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final model = StellarReceiveViewModel.from(
      target,
      evidence,
      DateTime.now(),
    );
    final minimum = model.minimum;
    final setup = setupPreview(target, evidence, DateTime.now());
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
      child: Column(
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            children: [
              NetworkBadge(target.network),
              const StellarLtrText('XLM'),
            ],
          ),
          const SizedBox(height: 16),
          ReceiveWarningBanner(
            message: l.stellarNoMemo,
            icon: Icons.info_outline,
            iconColor: Colors.white70,
            borderColor: Colors.white38,
          ),
          const SizedBox(height: 24),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: QrCodeCard(data: target.address),
          ),
          const SizedBox(height: 24),
          AddressDisplayCard(
            value: target.address,
            isInterTransfer: false,
            onCopy: onCopy,
            copyLabel: l.stellarCopy,
            addressContent: AddressChunks(target.address),
          ),
          const SizedBox(height: 24),
          Builder(
            builder: (ctx) => ReceiveActionButtons(
              copyLabel: l.stellarCopy,
              shareLabel: l.stellarShare,
              onCopy: onCopy,
              onShare: () {
                final box = ctx.findRenderObject()! as RenderBox;
                onShare(box.localToGlobal(Offset.zero) & box.size);
              },
            ),
          ),
          const SizedBox(height: 16),
          if (checked && model.activation == ActivationState.activationUnknown)
            BlockReasonBanner(l.stellarUnknown),
          if (checked && model.activation == ActivationState.unactivated) ...[
            BlockReasonBanner(l.stellarFirst),
            const SizedBox(height: 8),
            Text(l.stellarMinimum),
            if (minimum != null)
              StellarLtrText(stellarAmount(minimum, l.transactionUnavailable))
            else
              Text(l.transactionUnavailable),
          ],
          const SizedBox(height: 8),
          if (model.usdc)
            ReceiveWarningBanner(
              message: l.stellarReady,
              icon: Icons.check_circle_outline,
              iconColor: Colors.white,
              borderColor: Colors.white38,
            )
          else
            BlockReasonBanner(switch (setup?.state) {
              SetupState.pending => '${l.stellarPending} ${l.stellarBlocked}',
              SetupState.full => '${l.stellarFull} ${l.stellarBlocked}',
              _ => l.stellarBlocked,
            }),
          if (setup?.state == SetupState.absent && current != null)
            OutlinedButton(
              onPressed: () {
                if (current!()) {
                  showUsdcSetup(context, target, evidence!, current!);
                }
              },
              child: Text(l.stellarSetup),
            ),
          TextButton(
            onPressed: busy ? null : onRefresh,
            child: busy
                ? const CircularProgressIndicator()
                : Text(l.stellarCheck),
          ),
        ],
      ),
    );
  }
}
