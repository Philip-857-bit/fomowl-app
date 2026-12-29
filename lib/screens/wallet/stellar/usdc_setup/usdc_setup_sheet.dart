import 'dart:async';
import '../../../../models/stellar/network.dart';
import '../../../../services/stellar/transfers/stellar_testnet_session.dart';
import '../../widgets/send/send_primary_button.dart';
import '../review/stellar_confirmation.dart';
import 'package:flutter/material.dart';
import '../../../../constants/app_colors.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/stellar/values.dart';
import '../../../../services/stellar/account/stellar_receive_service.dart';
import '../widgets/address_chunks.dart';
import '../widgets/block_reason_banner.dart';
import '../widgets/network_badge.dart';
import '../widgets/stellar_ltr_text.dart';
import 'usdc_setup_view_model.dart';

Future<void> showUsdcSetup(
  BuildContext context,
  ReceiveTarget target,
  DepositEvidence evidence,
  bool Function() current,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.cardDark,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => _SetupSheet(target, evidence, current),
  );
}

class _SetupSheet extends StatefulWidget {
  final ReceiveTarget target;
  final DepositEvidence evidence;
  final bool Function() current;
  const _SetupSheet(this.target, this.evidence, this.current);
  @override
  State<_SetupSheet> createState() => _SetupState();
}

class _SetupState extends State<_SetupSheet> {
  late final Timer _timer;
  StellarTestnetSession? session;
  bool busy = false, submitted = false, failed = false;

  Future<void> _enable() async {
    if (busy || submitted || !widget.current()) return;
    setState(() {
      busy = true;
      failed = false;
    });
    final active = session = StellarTestnetSession(
      widget.target,
      () => mounted && widget.current(),
    );
    var reviews = 0;
    try {
      final result = await active.addUsdc(context, (review, ledger) async {
        if (!mounted || !widget.current()) return false;
        return confirmStellarReview(
          context,
          review,
          ledger,
          changed: reviews++ > 0,
        );
      });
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
      if (!widget.current() ||
          setupPreview(widget.target, widget.evidence, DateTime.now()) ==
              null) {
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
    final preview = widget.current()
        ? setupPreview(widget.target, widget.evidence, DateTime.now())
        : null;
    Widget line(String label, String value) => Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 12,
        children: [Text(label), StellarLtrText(value)],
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
                    l.stellarSetup,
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
            else if (preview == null || preview.state != SetupState.absent)
              BlockReasonBanner(l.stellarUnknown)
            else ...[
              NetworkBadge(widget.target.network),
              const SizedBox(height: 16),
              Text(l.stellarSetupInfo),
              const SizedBox(height: 16),
              Text(l.stellarIssuer),
              const SizedBox(height: 8),
              AddressChunks(preview.issuer),
              line(
                l.stellarLimit,
                stellarAmount(
                  StellarNumbers.maxI64,
                  l.transactionUnavailable,
                  unit: 'USDC',
                ),
              ),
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
              const SizedBox(height: 16),
              BlockReasonBanner(l.stellarBlocked),
              if (preview.shortfall == null &&
                  widget.target.network == StellarNetwork.testnet) ...[
                const SizedBox(height: 16),
                SendPrimaryButton(
                  label: l.stellarEnable,
                  isLoading: busy,
                  onPressed: _enable,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
