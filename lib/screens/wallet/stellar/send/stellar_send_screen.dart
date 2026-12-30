import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../../../../constants/app_colors.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/stellar/values.dart';
import '../../../../services/blockchain_service.dart';
import '../../../../services/stellar/account/stellar_receive_service.dart';
import '../../../../services/stellar/assets/stellar_pinned_assets.dart';
import '../../../../services/stellar/transfers/stellar_intent_service.dart';
import '../../../../services/stellar/transfers/stellar_memo_policy.dart';
import '../../../../services/stellar/transfers/stellar_payment_input.dart';
import '../../../../services/stellar/transfers/stellar_testnet_session.dart';
import '../../../../theme/app_chain_theme.dart';
import '../../../transaction/transaction_processing_screen.dart';
import '../../widgets/send/send_header.dart';
import '../../widgets/send/send_primary_button.dart';
import '../../widgets/send/send_receiver_step.dart';
import '../../widgets/transfer_confirmation/warning_banner.dart';
import '../receive/stellar_receive_screen.dart';
import '../review/stellar_confirmation.dart';
import '../widgets/block_reason_banner.dart';
import 'stellar_routing_input.dart';
import 'stellar_send_balance_bar.dart';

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
  final bool initialUsdc;
  final IssuedAsset? initialAsset;
  final DepositEvidence? initialEvidence;
  const StellarSendScreen({
    super.key,
    required this.target,
    this.initialUsdc = false,
    this.initialAsset,
    this.initialEvidence,
  });
  @override
  State<StellarSendScreen> createState() => _SendState();
}

class _SendState extends State<StellarSendScreen> {
  final service = StellarReceiveService();
  final routing = StellarRoutingInput();
  final amount = TextEditingController();
  TextEditingController get address => routing.address;
  TextEditingController get memo => routing.memo;
  StellarTransferSession? session;
  DepositEvidence? evidence;
  IssuedAsset? _selectedAsset;
  bool usdc = false,
      busy = false,
      loadingEvidence = false,
      _receiverSelected = false;
  int? _selectedPercentage;
  String _recipientLabel = '';
  String? problem;
  bool get ack => routing.ack;
  set ack(bool value) => routing.ack = value;
  StellarMemoType get kind => routing.kind;
  set kind(StellarMemoType value) => routing.kind = value;
  bool get muxed => address.text.startsWith('M');
  bool _isValidStellarAddress(String raw) =>
      RegExp(r'^(G[A-Z2-7]{55}|M[A-Z2-7]{68})$').hasMatch(raw.trim());
  bool current() =>
      mounted &&
      service.current(
        widget.target,
        context.read<BlockchainService>().activeWalletAddress,
      );

  @override
  void initState() {
    super.initState();
    usdc = widget.initialUsdc;
    _selectedAsset =
        widget.initialAsset ??
        (widget.initialUsdc ? pinnedUsdc(widget.target.network) : null);
    evidence = widget.initialEvidence;
    routing.addListener(_resetRouting);
    service.runtime.addListener(_policyChanged);
    if (evidence == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadEvidence());
    }
  }

  Future<void> _loadEvidence() async {
    if (!current() || loadingEvidence) return;
    setState(() => loadingEvidence = true);
    final next = await service.check(widget.target);
    if (!mounted) return;
    setState(() {
      loadingEvidence = false;
      if (current() && next != null) evidence = next;
    });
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

  Future<String?> _scanAddress() async {
    final result = await Navigator.pushNamed(context, '/qr-scanner');
    if (!current() || result == null) return null;
    final raw = result.toString().trim();
    if (!_isValidStellarAddress(raw)) {
      setState(() => problem = AppLocalizations.of(context).stellarInvalid);
      return null;
    }
    routing.applyScan(raw);
    return raw;
  }

  Future<void> review() async {
    if (busy || !current()) return;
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
    final active = session = StellarTransferSession(widget.target, current);
    var confirmations = 0, prepared = false;
    TransactionProgressController? progress;
    var progressClosed = false;
    try {
      final request = await paymentInput(
        network: widget.target.network,
        address: address.text.trim(),
        usdc: usdc,
        asset: _selectedAsset,
        amount: amount.text.trim(),
        kind: kind,
        memo: memo.text,
      );
      prepared = true;
      if (!mounted || !current()) return;
      await active.send(
        context,
        request,
        ack,
        (r, ledger) async {
          if (!current()) return false;
          return confirmStellarReview(
            context,
            r,
            ledger,
            changed: confirmations++ > 0,
          );
        },
        onSubmitting: (_) {
          if (!mounted) return;
          final controller = progress = TransactionProgressController(
            flow: TransactionProgressFlow.transfer,
          )..setSwapSubmitting();
          unawaited(
            Navigator.of(context)
                .pushNamed(
                  '/transaction-processing',
                  arguments: TransactionProcessingArguments(
                    controller: controller,
                    terminalRouteName: '/shell',
                    clearStackOnTerminalRoute: true,
                    networkKey: widget.target.network.networkKey,
                  ),
                )
                .whenComplete(() {
                  progressClosed = true;
                  controller.dispose();
                }),
          );
        },
        keepWaiting: () => !progressClosed && mounted,
        onProgress: (identity, outcome) {
          if (progressClosed || progress == null) return;
          final url = stellarExplorerTxUrl(
            widget.target.network,
            identity.transactionHash,
          );
          switch (outcome) {
            case StellarSubmissionOutcome.confirmed:
              progress!.setConfirmed(
                reference: identity.transactionHash,
                detailsUrl: url,
              );
            case StellarSubmissionOutcome.submitted:
              progress!.setSubmitted(
                reference: identity.transactionHash,
                detailsUrl: url,
              );
            case StellarSubmissionOutcome.unknown:
              progress!.setSubmissionUnknown(
                reference: identity.transactionHash,
                detailsUrl: url,
              );
            case StellarSubmissionOutcome.failed:
              progress!.setError(
                l.stellarCheckHistory,
                reference: identity.transactionHash,
                detailsUrl: url,
              );
          }
        },
      );
    } on StellarMemoBlocked catch (error) {
      problem =
          error.reason == MemoBlock.required ||
              error.reason == MemoBlock.emptyText
          ? l.stellarMissingMemo
          : l.stellarUnknown;
      if (progress != null && !progressClosed) {
        progress!.setError(problem!);
      }
    } on StellarDestinationBlocked {
      problem = l.stellarRecipientBlocked;
      if (progress != null && !progressClosed) {
        progress!.setError(problem!);
      }
    } catch (_) {
      problem = !prepared
          ? l.stellarInvalid
          : confirmations > 0
          ? l.stellarCheckHistory
          : l.stellarUnknown;
      if (progress != null && !progressClosed) {
        progress!.setError(problem!);
      }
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
    final allowed = service.current(widget.target, owner);
    final chain = AppChainTheme.forNetworkKeyInContext(
      context,
      widget.target.network.networkKey,
    );

    if (allowed && !_receiverSelected) {
      return SendReceiverStep(
        networkKey: widget.target.network.networkKey,
        walletScope: widget.target.wallet,
        controller: address,
        isValidAddress: _isValidStellarAddress,
        onSelected: (recipient) => setState(() {
          _recipientLabel = recipient.label;
          _receiverSelected = true;
          problem = null;
        }),
        onBack: () => Navigator.pop(context),
        onQrTap: _scanAddress,
      );
    }

    final rawAddr = address.text.trim();
    final receiverName = _recipientLabel.trim().isNotEmpty
        ? _recipientLabel.trim()
        : rawAddr.length > 12
        ? '${rawAddr.substring(0, 6)}...${rawAddr.substring(rawAddr.length - 5)}'
        : rawAddr;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            SendHeader(
              title: l.send,
              onBack: () {
                if (allowed && _receiverSelected) {
                  setState(() => _receiverSelected = false);
                } else {
                  Navigator.pop(context);
                }
              },
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
                child: AbsorbPointer(
                  absorbing: busy,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!allowed)
                        BlockReasonBanner(l.transactionUnavailable)
                      else ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF13161B),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFF2A333D)),
                          ),
                          child: Row(
                            children: [
                              const CircleAvatar(
                                radius: 18,
                                backgroundColor: Color(0xFF1E293B),
                                child: Icon(
                                  Icons.person_outline,
                                  color: Colors.white,
                                  size: 18,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'SENDING TO',
                                      style: GoogleFonts.inter(
                                        color: const Color(0xFF94A3B8),
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: 0.6,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      receiverName,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                        color: Colors.white,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              TextButton(
                                onPressed: () =>
                                    setState(() => _receiverSelected = false),
                                child: Text(
                                  'Change',
                                  style: TextStyle(color: chain.accentColor),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),
                        Text(
                          'ASSET',
                          style: GoogleFonts.inter(
                            color: const Color(0xFF94A3B8),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.7,
                          ),
                        ),
                        const SizedBox(height: 10),
                        StellarTokenSelectorCard(
                          network: widget.target.network,
                          usdc: usdc,
                          asset: _selectedAsset,
                          evidence: evidence,
                          accentColor: chain.accentColor,
                          onSelectUsdc: (v) {
                            if (usdc == v) return;
                            setState(() {
                              usdc = v;
                              _selectedAsset = v
                                  ? pinnedUsdc(widget.target.network)
                                  : null;
                              amount.clear();
                              _selectedPercentage = null;
                              ack = false;
                              problem = null;
                            });
                          },
                          onSelectAsset: (next) {
                            if (_selectedAsset == next) return;
                            setState(() {
                              _selectedAsset = next;
                              usdc = next == pinnedUsdc(widget.target.network);
                              amount.clear();
                              _selectedPercentage = null;
                              ack = false;
                              problem = null;
                            });
                          },
                        ),
                        const SizedBox(height: 24),
                        StellarSendBalanceBar(
                          controller: amount,
                          evidence: evidence,
                          network: widget.target.network,
                          usdc: usdc,
                          asset: _selectedAsset,
                          loading: loadingEvidence,
                          selectedPercentage: _selectedPercentage,
                          accentColor: chain.accentColor,
                          onRefresh: _loadEvidence,
                          onSelectPercentage: (value, pct) => setState(() {
                            amount.text = value;
                            _selectedPercentage = pct;
                            problem = null;
                          }),
                        ),
                        const SizedBox(height: 24),
                        if (muxed)
                          WarningBanner(
                            message: l.stellarMuxed,
                            accentColor: chain.accentColor,
                          )
                        else ...[
                          Text(
                            l.stellarMemo.toUpperCase(),
                            style: GoogleFonts.inter(
                              color: const Color(0xFF94A3B8),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.7,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            decoration: BoxDecoration(
                              color: const Color(0xFF13161B),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: const Color(0xFF2A333D),
                              ),
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<StellarMemoType>(
                                key: ValueKey(kind),
                                value: kind,
                                isExpanded: true,
                                dropdownColor: const Color(0xFF13161B),
                                style: GoogleFonts.inter(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                                items: [
                                  for (final t in StellarMemoType.values)
                                    DropdownMenuItem(
                                      value: t,
                                      child: Text(
                                        t == StellarMemoType.none
                                            ? l.stellarWithout
                                            : t.name,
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
                            ),
                          ),
                          if (kind == StellarMemoType.none)
                            CheckboxListTile(
                              contentPadding: const EdgeInsets.only(top: 6),
                              value: ack,
                              activeColor: chain.accentColor,
                              title: Text(
                                l.stellarAcknowledge,
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  color: Colors.white70,
                                ),
                              ),
                              onChanged: (v) => setState(() {
                                ack = v == true;
                                problem = null;
                              }),
                            )
                          else ...[
                            const SizedBox(height: 10),
                            Container(
                              decoration: BoxDecoration(
                                color: const Color(0xFF13161B),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: const Color(0xFF2A333D),
                                ),
                              ),
                              child: TextField(
                                controller: memo,
                                textDirection: TextDirection.ltr,
                                autocorrect: false,
                                enableSuggestions: false,
                                style: GoogleFonts.inter(
                                  color: Colors.white,
                                  fontSize: 14,
                                ),
                                decoration: InputDecoration(
                                  hintText: l.stellarMemo,
                                  hintStyle: const TextStyle(
                                    color: Color(0xFF64748B),
                                  ),
                                  border: InputBorder.none,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 14,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            WarningBanner(
                              message: l.stellarPublic,
                              accentColor: chain.accentColor,
                            ),
                          ],
                        ],
                        if (problem != null) ...[
                          const SizedBox(height: 12),
                          BlockReasonBanner(problem!),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            ),
            if (allowed)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
                child: SendPrimaryButton(
                  label: l.continue_,
                  isLoading: busy,
                  gradient: chain.buttonGradient,
                  shadowColor: chain.accentColor,
                  onPressed: review,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
