import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../../constants/app_colors.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/stellar/network.dart';
import '../../../../models/stellar/values.dart';
import '../../../../services/blockchain_service.dart';
import '../../../../services/stellar/account/stellar_receive_service.dart';
import '../../../../services/stellar/transfers/stellar_memo_policy.dart';
import '../../../../services/stellar/transfers/stellar_intent_service.dart';
import '../../../../services/stellar/transfers/stellar_payment_input.dart';
import '../../../../services/stellar/transfers/stellar_testnet_session.dart';
import '../../widgets/send/address_input_field.dart';
import '../../widgets/send/send_header.dart';
import '../../widgets/send/send_primary_button.dart';
import '../receive/stellar_receive_screen.dart';
import 'stellar_routing_input.dart';
import '../review/stellar_confirmation.dart';
import '../widgets/block_reason_banner.dart';
import '../widgets/network_badge.dart';

class StellarSendOption extends StatelessWidget {
  final String wallet;
  const StellarSendOption(this.wallet, {super.key});
  @override
  Widget build(BuildContext context) => StellarReceiveOptions(
    wallet,
    sendBuilder: (target) => StellarSendScreen(target: target),
  );
}

class StellarSendScreen extends StatefulWidget {
  final ReceiveTarget target;
  const StellarSendScreen({super.key, required this.target});
  @override
  State<StellarSendScreen> createState() => _SendState();
}

class _SendState extends State<StellarSendScreen> {
  final service = StellarReceiveService();
  final routing = StellarRoutingInput();
  TextEditingController get address => routing.address;
  final amount = TextEditingController();
  TextEditingController get memo => routing.memo;
  StellarTestnetSession? session;
  bool usdc = false, busy = false, submitted = false;
  bool get ack => routing.ack;
  set ack(bool value) => routing.ack = value;
  String? problem;
  StellarMemoType get kind => routing.kind;
  set kind(StellarMemoType value) => routing.kind = value;
  bool get muxed => address.text.startsWith('M');
  bool current() =>
      mounted &&
      widget.target.network == StellarNetwork.testnet &&
      service.current(
        widget.target,
        context.read<BlockchainService>().activeWalletAddress,
      );
  @override
  void initState() {
    super.initState();
    routing.addListener(_resetRouting);
    service.runtime.addListener(_policyChanged);
  }

  void _resetRouting() => setState(() => problem = null);

  void _policyChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    session?.dispose();
    service.runtime.removeListener(_policyChanged);
    service.dispose();
    routing.dispose();
    amount.dispose();
    super.dispose();
  }

  Future<void> scan() async {
    final result = await Navigator.pushNamed(context, '/qr-scanner');
    if (!current() || result == null) return;
    final raw = result.toString();
    if (!RegExp(r'^(G[A-Z2-7]{55}|M[A-Z2-7]{68})$').hasMatch(raw)) {
      setState(() => problem = AppLocalizations.of(context).stellarInvalid);
      return;
    }
    routing.applyScan(raw);
  }

  Future<void> review() async {
    if (busy || submitted || !current()) return;
    final l = AppLocalizations.of(context);
    if (muxed && kind != StellarMemoType.none) {
      setState(() => problem = l.stellarMuxed);
      return;
    }
    if (!muxed && kind == StellarMemoType.none && !ack) {
      setState(() => problem = l.stellarAcknowledge);
      return;
    }
    setState(() {
      problem = null;
      busy = true;
    });
    final active = session = StellarTestnetSession(widget.target, current);
    var confirmations = 0;
    var prepared = false;
    try {
      final request = await paymentInput(
        network: widget.target.network,
        address: address.text,
        usdc: usdc,
        amount: amount.text,
        kind: kind,
        memo: memo.text,
      );
      prepared = true;
      if (!mounted || !current()) return;
      final result = await active.send(context, request, ack, (
        review,
        ledger,
      ) async {
        if (!current()) return false;
        return confirmStellarReview(
          context,
          review,
          ledger,
          changed: confirmations++ > 0,
        );
      });
      submitted = result != null;
    } on StellarMemoBlocked catch (error) {
      problem =
          error.reason == MemoBlock.required ||
              error.reason == MemoBlock.emptyText
          ? l.stellarMissingMemo
          : l.stellarUnknown;
    } on StellarDestinationBlocked {
      problem = l.stellarRecipientBlocked;
    } catch (_) {
      problem = !prepared
          ? l.stellarInvalid
          : confirmations > 0
          ? l.stellarCheckHistory
          : l.stellarUnknown;
    } finally {
      active.dispose();
      session = null;
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final owner = context.select<BlockchainService, String>(
      (s) => s.activeWalletAddress,
    );
    final allowed =
        widget.target.network == StellarNetwork.testnet &&
        service.current(widget.target, owner);
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            children: [
              SendHeader(
                title: l.sendToken,
                onBack: () => Navigator.pop(context),
              ),
              Padding(
                padding: const EdgeInsets.all(24),
                child: AbsorbPointer(
                  absorbing: busy,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      NetworkBadge(widget.target.network),
                      if (!allowed)
                        BlockReasonBanner(l.transactionUnavailable)
                      else if (submitted)
                        Text(l.stellarSubmitted)
                      else ...[
                        const SizedBox(height: 16),
                        SegmentedButton<bool>(
                          segments: const [
                            ButtonSegment(value: false, label: Text('XLM')),
                            ButtonSegment(value: true, label: Text('USDC')),
                          ],
                          selected: {usdc},
                          onSelectionChanged: (v) => setState(() {
                            usdc = v.single;
                            amount.clear();
                            ack = false;
                            problem = null;
                          }),
                        ),
                        const SizedBox(height: 20),
                        AddressInputField(
                          controller: address,
                          isInterTransfer: false,
                          label: l.stellarAddress,
                          hint: l.enterReceivingAddress,
                          onQrTap: scan,
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: amount,
                          textDirection: TextDirection.ltr,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: l.amount,
                            suffixText: usdc ? 'USDC' : 'XLM',
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (muxed)
                          BlockReasonBanner(l.stellarMuxed)
                        else ...[
                          DropdownButtonFormField<StellarMemoType>(
                            key: ValueKey(kind),
                            initialValue: kind,
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: l.stellarMemo,
                            ),
                            items: [
                              for (final type in StellarMemoType.values)
                                DropdownMenuItem(
                                  value: type,
                                  child: Text(
                                    type == StellarMemoType.none
                                        ? l.stellarWithout
                                        : type.name,
                                  ),
                                ),
                            ],
                            onChanged: (v) => setState(() {
                              kind = v!;
                              memo.clear();
                              ack = false;
                              problem = null;
                            }),
                          ),
                          if (kind == StellarMemoType.none)
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              value: ack,
                              title: Text(l.stellarAcknowledge),
                              onChanged: (v) => setState(() {
                                ack = v == true;
                                problem = null;
                              }),
                            )
                          else ...[
                            TextField(
                              controller: memo,
                              textDirection: TextDirection.ltr,
                              autocorrect: false,
                              enableSuggestions: false,
                              decoration: InputDecoration(
                                labelText: l.stellarMemo,
                              ),
                            ),
                            const SizedBox(height: 12),
                            BlockReasonBanner(l.stellarPublic),
                          ],
                        ],
                        if (problem != null) BlockReasonBanner(problem!),
                        const SizedBox(height: 20),
                        SendPrimaryButton(
                          label: l.continue_,
                          isLoading: busy,
                          onPressed: review,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
