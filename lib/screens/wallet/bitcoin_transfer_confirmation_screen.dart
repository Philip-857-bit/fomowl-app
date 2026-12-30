import '../../constants/app_colors.dart';
import '../../models/bitcoin_network_data.dart';
import '../../widgets/advanced_transaction_details.dart';
import 'widgets/transfer_confirmation/amount_summary.dart';
import 'widgets/transfer_confirmation/transfer_header.dart';
import 'widgets/transfer_confirmation/warning_banner.dart';
import '../../theme/app_chain_theme.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/app_localizations_en.dart';
import 'package:flutter/material.dart';
import '../../models/bitcoin_account_state.dart';
import '../../models/bitcoin_bill_funding_plan.dart';
import '../../models/bitcoin_bridge_quote.dart';
import '../../utils/amount_utils.dart';
import '../../services/bitcoin/bitcoin_native_crypto.dart';
import '../../services/bitcoin/bitcoin_send_service.dart';
import '../../src/rust/api/bitcoin_single_key.dart';
import '../../src/rust/api/bitcoin_transaction.dart';
import '../../utils/bitcoin_amount_utils.dart';

/// Displays and approves one immutable SDK plan. It never estimates EVM gas.
class BitcoinTransferConfirmationScreen extends StatefulWidget {
  final BitcoinPreparedTransfer transfer;
  final BitcoinBillFundingPlan? billInvoice;
  final BitcoinBridgeQuote? bridgeQuote;
  final String? bridgeDestinationName;
  final String? bridgeDestinationSymbol;
  final Future<void> Function(BitcoinPreparedTransfer)? onConfirm;
  const BitcoinTransferConfirmationScreen({
    super.key,
    required this.transfer,
    this.billInvoice,
    this.bridgeQuote,
    this.bridgeDestinationName,
    this.bridgeDestinationSymbol,
    this.onConfirm,
  });
  @override
  State<BitcoinTransferConfirmationScreen> createState() =>
      _BitcoinTransferConfirmationScreenState();
}

class _BitcoinTransferConfirmationScreenState
    extends State<BitcoinTransferConfirmationScreen> {
  bool _verified = false;
  bool _busy = false;
  bool _validationStarted = false;
  int _validationGeneration = 0;
  String? _error;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_validationStarted) {
      _validationStarted = true;
      _validate();
    }
  }

  @override
  void didUpdateWidget(covariant BitcoinTransferConfirmationScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.transfer, widget.transfer) ||
        !identical(oldWidget.billInvoice, widget.billInvoice) ||
        !identical(oldWidget.bridgeQuote, widget.bridgeQuote)) {
      _verified = false;
      _error = null;
      _validate();
    }
  }

  Future<void> _validate() async {
    final generation = ++_validationGeneration;
    try {
      final transfer = widget.transfer;
      final invoice = widget.billInvoice;
      final bridge = widget.bridgeQuote;
      if (bridge != null &&
          (invoice != null ||
              !bridge.committed ||
              !bridge.request.bitcoinOrigin ||
              transfer.network != BitcoinProductNetwork.mainnet ||
              transfer.recipients.length != 1 ||
              transfer.recipients.single.address != bridge.depositAddress ||
              transfer.recipientTotalSat != bridge.request.amount ||
              transfer.recipients.single.amountSat != bridge.request.amount ||
              !DateTime.now().isBefore(bridge.approvalExpiresAt))) {
        throw StateError(
          'Bitcoin bridge quote does not match the approved plan',
        );
      }
      if (invoice != null &&
          (transfer.walletIdentity.trim().toLowerCase() !=
                  invoice.walletIdentity ||
              transfer.network != invoice.network ||
              transfer.recipients.length != 1 ||
              transfer.recipients.single.address != invoice.destination ||
              transfer.recipientTotalSat != invoice.amountSat ||
              transfer.recipients.single.amountSat != invoice.amountSat)) {
        throw StateError(
          'Bitcoin bill invoice does not match the approved plan',
        );
      }
      if (transfer.isSingleKey) {
        final single = transfer.singleKeyPlan!;
        final singleNet =
            single.account.network ==
            NativeBitcoinCrypto.networkDto(transfer.network);
        if (!singleNet ||
            single.recipients.length != 1 ||
            single.unsignedTxHex.isEmpty) {
          throw StateError('Bitcoin confirmation identity mismatch');
        }
        final script = await bitcoinSingleKeyScriptPubkey(
          account: single.account,
        );
        if (single.selectedUtxos.any(
          (u) => u.scriptPubkeyHex.toLowerCase() != script.toLowerCase(),
        )) {
          throw StateError('Bitcoin single-key input ownership mismatch');
        }
      } else {
        final account = NativeBitcoinCrypto.metadata(transfer.plan.account);
        if (account.network != transfer.network ||
            account.purpose != transfer.purpose ||
            transfer.recipients.length != 1) {
          throw StateError('Bitcoin confirmation identity mismatch');
        }
        await validateBitcoinTransferPlan(plan: transfer.plan);
      }
      if (mounted && generation == _validationGeneration) {
        setState(() => _verified = true);
      }
    } catch (_) {
      if (mounted && generation == _validationGeneration) {
        setState(
          () => _error =
              (Localizations.of<AppLocalizations>(context, AppLocalizations) ??
                      AppLocalizationsEn())
                  .bitcoinInvalidPlan,
        );
      }
    }
  }

  Future<void> _confirm() async {
    if (!_verified || _busy || widget.onConfirm == null) return;
    setState(() => _busy = true);
    try {
      if (widget.bridgeQuote case final bridge?) {
        if (!DateTime.now().isBefore(bridge.approvalExpiresAt)) {
          throw StateError('Bitcoin bridge quote expired');
        }
      }
      await widget.onConfirm!(widget.transfer);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              (Localizations.of<AppLocalizations>(context, AppLocalizations) ??
                      AppLocalizationsEn())
                  .bitcoinTransferFailed,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _btc(BigInt sats) {
    final parts = BitcoinAmountUtils.format(sats).split('.');
    return '${parts.first}.${(parts.length == 2 ? parts.last : '').padRight(8, '0')} BTC';
  }

  Widget _detail(
    String label,
    String value, {
    String? secondary,
    bool total = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 3,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              color: total ? Colors.white : Colors.white60,
              fontWeight: total ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 5,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              SelectableText(
                value,
                textAlign: TextAlign.end,
                style: TextStyle(
                  fontSize: total ? 16 : 14,
                  color: Colors.white,
                  fontWeight: total ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              if (secondary != null) ...[
                const SizedBox(height: 4),
                Text(
                  secondary,
                  style: const TextStyle(fontSize: 12, color: Colors.white60),
                ),
              ],
            ],
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l =
        Localizations.of<AppLocalizations>(context, AppLocalizations) ??
        AppLocalizationsEn();
    final chain = context.chainTheme;
    final transfer = widget.transfer;
    final actionStyle = FilledButton.styleFrom(
      backgroundColor: chain.accentColor,
      foregroundColor: chain.accentColor.computeLuminance() > 0.35
          ? Colors.black
          : Colors.white,
      minimumSize: const Size(double.infinity, 56),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
    );
    final speed = switch (transfer.requestedFeeTier) {
      BitcoinFeeTier.economy => l.bitcoinEconomy,
      BitcoinFeeTier.normal => l.bitcoinNormal,
      BitcoinFeeTier.priority => l.bitcoinPriority,
    };
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            TransferHeader(
              onBack: () => Navigator.pop(context),
              accentColor: chain.accentColor,
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: AppColors.cardDark,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l.confirmTransfer,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 32),
                        if (!_verified && _error == null)
                          Center(
                            child: CircularProgressIndicator(
                              color: chain.accentColor,
                            ),
                          ),
                        if (_verified) ...[
                          AmountSummary(
                            amountText: _btc(
                              transfer.recipientTotalSat,
                            ).replaceFirst(' BTC', ''),
                            symbol: 'BTC',
                            fitAmount: true,
                            title: l.transactionAmountToSend,
                            accentColor: chain.accentColor,
                          ),
                          const SizedBox(height: 28),
                          if (widget.bridgeQuote case final bridge?) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.05),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Column(
                                children: [
                                  _detail(
                                    'Bridge destination',
                                    widget.bridgeDestinationName ??
                                        'Chain ${bridge.request.destinationChainId}',
                                  ),
                                  _detail(
                                    'Receive address',
                                    bridge.request.recipient,
                                  ),
                                  _detail(
                                    'Minimum received',
                                    '${AmountUtils.formatBaseUnits(bridge.minimumAmountOut, bridge.destinationDecimals, maxFractionDigits: bridge.destinationDecimals)} ${widget.bridgeDestinationSymbol ?? bridge.request.destinationCurrency}',
                                  ),
                                  _detail('Provider', 'Relay'),
                                  _detail(
                                    'Refund address',
                                    bridge.request.sender,
                                  ),
                                  _detail(
                                    'Approve before',
                                    TimeOfDay.fromDateTime(
                                      bridge.approvalExpiresAt.toLocal(),
                                    ).format(context),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 20),
                          ],
                          if (widget.billInvoice case final invoice?) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.05),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Column(
                                children: [
                                  _detail(
                                    'Bill',
                                    '${invoice.serviceType} · ${invoice.serviceId}',
                                  ),
                                  _detail('Beneficiary', invoice.beneficiary),
                                  _detail(
                                    'Bill amount',
                                    'NGN ${invoice.amountKobo ~/ BigInt.from(100)}.${(invoice.amountKobo % BigInt.from(100)).toString().padLeft(2, '0')}',
                                  ),
                                  _detail('Reference', invoice.reference),
                                ],
                              ),
                            ),
                            const SizedBox(height: 20),
                          ],
                          Text(
                            l.transactionDetails,
                            style: const TextStyle(
                              fontSize: 11,
                              letterSpacing: 1,
                              fontWeight: FontWeight.w500,
                              color: Colors.white60,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Column(
                              children: [
                                _detail(
                                  l.swapToLabel,
                                  transfer.recipients.single.address,
                                ),
                                const Divider(
                                  color: AppColors.divider,
                                  height: 1,
                                ),
                                _detail(
                                  l.network,
                                  transfer.network ==
                                          BitcoinProductNetwork.mainnet
                                      ? 'Bitcoin'
                                      : 'Bitcoin Testnet4',
                                ),
                                const Divider(
                                  color: AppColors.divider,
                                  height: 1,
                                ),
                                _detail(
                                  l.bitcoinNetworkFee,
                                  _btc(transfer.feeSat),
                                  secondary: '${transfer.feeSat} sats',
                                ),
                                if (transfer.showFeeTier)
                                  _detail(l.bitcoinSpeed, speed),
                                const Divider(
                                  color: AppColors.divider,
                                  height: 1,
                                ),
                                _detail(
                                  l.transactionTotal,
                                  _btc(
                                    transfer.recipientTotalSat +
                                        transfer.feeSat,
                                  ),
                                  total: true,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          AdvancedTransactionDetails(
                            title: l.advancedTransactionDetails,
                            items: [
                              AdvancedTransactionDetail(
                                label: l.bitcoinInputType,
                                value: transfer.purpose == BitcoinPurpose.bip84
                                    ? l.bitcoinNativeSegwit
                                    : l.bitcoinTaproot,
                              ),
                              AdvancedTransactionDetail(
                                label: l.bitcoinFeeRate,
                                value: '${transfer.feeRateSatVb} sat/vB',
                              ),
                              AdvancedTransactionDetail(
                                label: l.bitcoinEstimatedSize,
                                value: '${transfer.estimatedVbytes} vB',
                              ),
                              AdvancedTransactionDetail(
                                label: l.bitcoinReplaceByFee,
                                value: transfer.rbf
                                    ? l.bitcoinEnabled
                                    : l.bitcoinDisabled,
                              ),
                            ],
                          ),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 20),
                          Text(
                            _error!,
                            key: const Key('bitcoin-confirmation-error'),
                            style: const TextStyle(color: AppColors.error),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: WarningBanner(
                      message: l.transferWarningMessage,
                      accentColor: chain.accentColor,
                    ),
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(
                key: const Key('bitcoin-confirm-transfer'),
                style: actionStyle,
                onPressed: _verified && !_busy && widget.onConfirm != null
                    ? _confirm
                    : null,
                child: _busy
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Flexible(child: Text(l.bitcoinPreparingTransfer)),
                        ],
                      )
                    : Text(l.confirmTransfer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
