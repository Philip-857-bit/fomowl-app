import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../constants/app_colors.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/stellar/account.dart';
import '../../../../models/stellar/transaction.dart';
import '../../../../models/stellar/values.dart';
import '../../../../models/token.dart';
import '../../../../services/stellar/transfers/stellar_intent_service.dart';
import '../../../../theme/app_chain_theme.dart';
import '../../../../widgets/advanced_transaction_details.dart';
import '../../../../widgets/entrance_motion.dart';
import '../../widgets/transfer_confirmation/amount_summary.dart';
import '../../widgets/transfer_confirmation/confirm_button.dart';
import '../../widgets/transfer_confirmation/transaction_details_card.dart';
import '../../widgets/transfer_confirmation/transfer_header.dart';
import '../../widgets/transfer_confirmation/warning_banner.dart';
import '../widgets/stellar_ltr_text.dart';

String _shortenAddress(String address) {
  if (address.length <= 12) return address;
  return '${address.substring(0, 6)}...${address.substring(address.length - 4)}';
}

/// Full-screen confirmation matching `TransferConfirmationScreen`.
class StellarConfirmationScreen extends StatefulWidget {
  final StellarReview review;
  final LedgerParameters ledger;
  final bool changed;
  final ValueChanged<bool> onDecision;

  const StellarConfirmationScreen({
    super.key,
    required this.review,
    required this.ledger,
    required this.changed,
    required this.onDecision,
  });

  @override
  State<StellarConfirmationScreen> createState() =>
      _StellarConfirmationScreenState();
}

class _StellarConfirmationScreenState extends State<StellarConfirmationScreen> {
  bool _accepted = false;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final review = widget.review;
    final i = review.intent;
    final asset = i.summary.asset;
    final setup = i.summary.operation == StellarOperation.changeTrust;
    final removing = setup && i.summary.amountOrLimit == BigInt.zero;
    final create = i.summary.operation == StellarOperation.createAccount;
    final memo = i.summary.memo;
    final unit = asset is IssuedAsset ? asset.code : 'XLM';
    final chain = AppChainTheme.forNetworkKeyInContext(
      context,
      i.network.networkKey,
    );
    final title = setup
        ? (removing ? 'DISABLE USDC' : 'ENABLE USDC')
        : 'AMOUNT TO SEND';
    final actionLabel = removing
        ? 'Disable USDC'
        : setup
        ? l.stellarEnable
        : l.confirmTransfer;
    final netLabel = i.network.name == 'testnet'
        ? 'Stellar · ${l.stellarTestnet}'
        : 'Stellar';
    final feeDisplay = stellarAmount(
      i.confirmedMaxFee,
      l.transactionUnavailable,
      unit: 'XLM',
    );
    final toFull = setup
        ? (asset as IssuedAsset).issuer
        : i.summary.destination!.address;
    final maxTotalDisplay = setup
        ? feeDisplay
        : asset is IssuedAsset
        ? '${stellarAmount(i.summary.amountOrLimit, l.transactionUnavailable, unit: unit)} + $feeDisplay'
        : stellarAmount(
            i.summary.amountOrLimit + i.confirmedMaxFee,
            l.transactionUnavailable,
            unit: 'XLM',
          );
    final token = Token(
      symbol: unit,
      name: unit == 'USDC' ? 'USD Coin' : 'Stellar',
      balance: 0,
      valueUsd: 0,
      changePercent24h: 0,
      decimals: 7,
      networkKey: i.network.networkKey,
    );
    final details = <AdvancedTransactionDetail>[
      if (!setup)
        AdvancedTransactionDetail(
          label: memo.type == StellarMemoType.none
              ? l.stellarMemo
              : '${l.stellarMemo} (${memo.type.name})',
          value: memo.type == StellarMemoType.none
              ? l.stellarWithout
              : memo.value,
          selectable: memo.type != StellarMemoType.none,
        ),
      if (!setup)
        AdvancedTransactionDetail(
          label: l.swapToLabel,
          value: i.summary.destination!.address,
          selectable: true,
        ),
      if (asset is IssuedAsset)
        AdvancedTransactionDetail(
          label: l.stellarIssuer,
          value: asset.issuer,
          selectable: true,
        ),
      if (setup && !removing)
        AdvancedTransactionDetail(
          label: l.stellarReserve,
          value: stellarAmount(
            widget.ledger.baseReserveStroops,
            l.transactionUnavailable,
            unit: 'XLM',
          ),
        ),
      if (create)
        AdvancedTransactionDetail(
          label: l.stellarMinimum,
          value: stellarAmount(
            widget.ledger.baseReserveStroops * BigInt.two,
            l.transactionUnavailable,
            unit: 'XLM',
          ),
        ),
    ];

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            EntranceMotion(
              beginOffset: const Offset(0, -0.04),
              child: TransferHeader(
                onBack: () => widget.onDecision(false),
                accentColor: chain.accentColor,
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    EntranceMotion(
                      delay: const Duration(milliseconds: 70),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 16),
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(
                          color: AppColors.cardDark,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                GestureDetector(
                                  onTap: () => widget.onDecision(false),
                                  child: Container(
                                    width: 32,
                                    height: 32,
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(
                                        alpha: 0.1,
                                      ),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.close,
                                      color: Colors.white,
                                      size: 16,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Flexible(
                                  child: Text(
                                    l.confirmTransfer,
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 32),
                            AmountSummary(
                              title: title,
                              amountText: setup
                                  ? (removing
                                        ? '0'
                                        : i.summary.amountOrLimit ==
                                                  StellarNumbers.maxI64
                                              ? 'Unlimited'
                                              : stellarAmount(
                                                  i.summary.amountOrLimit,
                                                  l.transactionUnavailable,
                                                  unit: '',
                                                ).trim())
                                  : stellarAmount(
                                      i.summary.amountOrLimit,
                                      l.transactionUnavailable,
                                      unit: '',
                                    ).trim(),
                              symbol: unit,
                              accentColor: chain.accentColor,
                            ),
                            const SizedBox(height: 28),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                l.transactionDetails,
                                style: TextStyle(
                                  fontSize: 11,
                                  letterSpacing: 1,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.white.withValues(alpha: 0.5),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            TransactionDetailsCard(
                              fromAddress: _shortenAddress(i.source),
                              toAddress: _shortenAddress(toFull),
                              network: netLabel,
                              token: token,
                              chainId: null,
                              isLoadingGas: false,
                              gasLabel: l.stellarFee,
                              gasValue: feeDisplay,
                              gasValueUsd: '',
                              totalLabel: l.transactionTotal,
                              maxTotalDisplay: maxTotalDisplay,
                            ),
                            if (details.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              AdvancedTransactionDetails(
                                title: l.advancedTransactionDetails,
                                initiallyExpanded: true,
                                items: details,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    EntranceMotion(
                      delay: const Duration(milliseconds: 140),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Column(
                          children: [
                            if (widget.changed) ...[
                              WarningBanner(
                                message: l.stellarChanged,
                                accentColor: chain.accentColor,
                              ),
                              const SizedBox(height: 12),
                            ],
                            if (review.duplicate) ...[
                              WarningBanner(
                                message: l.stellarDuplicate,
                                accentColor: chain.accentColor,
                              ),
                              const SizedBox(height: 12),
                            ],
                            if (create) ...[
                              WarningBanner(
                                message: l.stellarActivation,
                                accentColor: chain.accentColor,
                              ),
                              const SizedBox(height: 12),
                            ],
                            if (review.warnDelay) ...[
                              WarningBanner(
                                message: l.stellarDelay,
                                accentColor: chain.accentColor,
                              ),
                              const SizedBox(height: 12),
                            ],
                            WarningBanner(
                              message: l.transferWarningMessage,
                              accentColor: chain.accentColor,
                            ),
                            if (review.highFee) ...[
                              const SizedBox(height: 12),
                              CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                activeColor: chain.accentColor,
                                title: Text(
                                  l.stellarHigh,
                                  style: GoogleFonts.outfit(
                                    fontSize: 13,
                                    color: Colors.white70,
                                  ),
                                ),
                                value: _accepted,
                                onChanged: (v) =>
                                    setState(() => _accepted = v == true),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
            EntranceMotion(
              delay: const Duration(milliseconds: 210),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: ConfirmButton(
                  isLoading: false,
                  onPressed: () => widget.onDecision(true),
                  label: actionLabel,
                  enabled: !review.highFee || _accepted,
                  gradient: chain.buttonGradient,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<bool> confirmStellarReview(
  BuildContext context,
  StellarReview review,
  LedgerParameters ledger, {
  required bool changed,
}) async {
  final l = AppLocalizations.of(context);
  final chain = AppChainTheme.forNetworkKeyInContext(
    context,
    review.intent.network.networkKey,
  );
  if (review.duplicate) {
    final acknowledged = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        backgroundColor: AppColors.cardDark,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        scrollable: true,
        title: Text(
          l.actionRequired,
          style: GoogleFonts.outfit(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
        content: Text(
          l.stellarDuplicate,
          style: GoogleFonts.outfit(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(
              l.cancel,
              style: GoogleFonts.outfit(color: Colors.white60),
            ),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: chain.primaryColor),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(
              l.continue_,
              style: GoogleFonts.outfit(color: Colors.white),
            ),
          ),
        ],
      ),
    );
    if (acknowledged != true || !context.mounted) return false;
  }
  return await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(
          builder: (routeContext) => StellarConfirmationScreen(
            review: review,
            ledger: ledger,
            changed: changed,
            onDecision: (ok) => Navigator.pop(routeContext, ok),
          ),
        ),
      ) ??
      false;
}
