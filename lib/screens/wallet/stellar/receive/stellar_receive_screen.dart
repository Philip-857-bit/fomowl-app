import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../../../constants/app_colors.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/stellar/values.dart';
import '../../../../services/blockchain_service.dart';
import '../../../../services/stellar/account/stellar_activation.dart';
import '../../../../services/stellar/account/stellar_receive_service.dart';
import '../../../../utils/toast_utils.dart';
import '../../widgets/send/send_header.dart';
import '../widgets/block_reason_banner.dart';
import '../widgets/network_badge.dart';
import '../widgets/stellar_ltr_text.dart';
import 'stellar_receive_view_model.dart';
import 'stellar_receive_content.dart';

/// Optional network choices below the wallet's existing receive selector.
class StellarReceiveOptions extends StatefulWidget {
  final String wallet;
  final Widget Function(ReceiveTarget)? sendBuilder;
  final Widget Function(ReceiveTarget)? historyBuilder;
  StellarReceiveOptions(this.wallet, {this.sendBuilder, this.historyBuilder})
    : super(key: ValueKey(wallet));
  @override
  State<StellarReceiveOptions> createState() => _OptionsState();
}

class _OptionsState extends State<StellarReceiveOptions> {
  final service = StellarReceiveService();
  List<ReceiveTarget> targets = const [];
  int run = 0;
  @override
  void initState() {
    super.initState();
    service.runtime.addListener(reload);
    reload();
  }

  void reload() {
    final ticket = ++run;
    if (targets.isNotEmpty) setState(() => targets = const []);
    service.choices(widget.wallet).then((items) {
      if (mounted && ticket == run) setState(() => targets = items);
    });
  }

  @override
  void dispose() {
    service.runtime.removeListener(reload);
    service.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.center,
    children: [
      for (final target in targets)
        if (service.current(target, widget.wallet))
          TextButton.icon(
            icon: Icon(
              widget.historyBuilder != null
                  ? Icons.history
                  : widget.sendBuilder == null
                  ? Icons.qr_code_rounded
                  : Icons.north_east_rounded,
              color: AppColors.accentRed,
            ),
            label: Wrap(
              spacing: 6,
              children: [
                NetworkBadge(target.network),
                StellarLtrText(
                  widget.historyBuilder != null
                      ? AppLocalizations.of(context).history
                      : widget.sendBuilder == null
                      ? 'XLM'
                      : 'XLM / USDC',
                ),
              ],
            ),
            onPressed: () {
              if (!service.current(
                target,
                context.read<BlockchainService>().activeWalletAddress,
              )) {
                return;
              }
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      widget.historyBuilder?.call(target) ??
                      widget.sendBuilder?.call(target) ??
                      StellarReceiveScreen(target: target),
                ),
              );
            },
          ),
    ],
  );
}

class StellarReceiveScreen extends StatefulWidget {
  final ReceiveTarget target;
  final bool initialUsdc;
  final IssuedAsset? initialAsset;
  const StellarReceiveScreen({
    super.key,
    required this.target,
    this.initialUsdc = false,
    this.initialAsset,
  });
  @override
  State<StellarReceiveScreen> createState() => _ReceiveState();
}

class _ReceiveState extends State<StellarReceiveScreen> {
  final service = StellarReceiveService();
  Timer? timer;
  DepositEvidence? evidence;
  bool checked = false, busy = false;
  bool current() =>
      mounted &&
      service.current(
        widget.target,
        context.read<BlockchainService>().activeWalletAddress,
      );
  @override
  void initState() {
    super.initState();
    service.runtime.addListener(policyChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => refresh());
  }

  void policyChanged() {
    if (!mounted) return;
    setState(() {
      evidence = null;
      checked = false;
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    service.runtime.removeListener(policyChanged);
    service.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    if (!current() || busy) return;
    timer?.cancel();
    setState(() {
      busy = true;
      evidence = null;
      checked = false;
    });
    final result = await service.check(widget.target);
    if (!mounted) return;
    setState(() {
      busy = false;
      checked = true;
      evidence = current() ? result : null;
    });
    if (evidence != null) {
      timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        if (StellarReceiveViewModel.from(
              widget.target,
              evidence,
              DateTime.now(),
            ).activation ==
            ActivationState.activationUnknown) {
          timer.cancel();
          setState(() => evidence = null);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final identity = context.select<BlockchainService, String>(
      (service) => service.activeWalletAddress,
    );
    final l = AppLocalizations.of(context);
    final target = widget.target;
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            children: [
              SendHeader(
                title: l.receiveTokenTitle,
                onBack: () => Navigator.pop(context),
              ),
              if (service.current(target, identity))
                StellarReceiveContent(
                  target: target,
                  current: current,
                  checked: checked,
                  initialUsdc: widget.initialUsdc,
                  initialAsset: widget.initialAsset,
                  busy: busy,
                  evidence: evidence,
                  onRefresh: refresh,
                  onCopy: () {
                    if (!current()) return;
                    Clipboard.setData(ClipboardData(text: target.address));
                    ToastUtils.showSuccess(l.addressCopied);
                  },
                  onShare: (origin) {
                    if (!current()) return;
                    SharePlus.instance.share(
                      ShareParams(
                        text: target.address,
                        sharePositionOrigin: origin,
                      ),
                    );
                  },
                )
              else
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: BlockReasonBanner(l.transactionUnavailable),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
