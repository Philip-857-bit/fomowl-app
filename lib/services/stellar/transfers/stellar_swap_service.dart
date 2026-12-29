import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../config/app_environment.dart';
import '../../../models/stellar/account.dart';
import '../../../models/stellar/values.dart';
import '../../../screens/transaction/transaction_processing_screen.dart';
import '../../bridge_service.dart';
import '../../http_client_service.dart';
import '../account/stellar_receive_service.dart';
import 'stellar_intent_service.dart';
import 'stellar_payment_input.dart';
import 'stellar_testnet_session.dart';

class StellarSwapQuote {
  final String protocol;
  final String amountIn;
  final String amountOut;
  final String minAmountOut;
  final String? unsignedXdr;
  final Map<String, dynamic>? pathPayment;

  const StellarSwapQuote({
    required this.protocol,
    required this.amountIn,
    required this.amountOut,
    required this.minAmountOut,
    this.unsignedXdr,
    this.pathPayment,
  });

  factory StellarSwapQuote.fromJson(Map<String, dynamic> json) {
    final txData = json['tx_data'] is Map
        ? Map<String, dynamic>.from(json['tx_data'] as Map)
        : const <String, dynamic>{};
    final rawAmountOut =
        json['amount_out']?.toString() ?? json['buyAmount']?.toString() ?? '';
    final rawMin =
        txData['minBuyAmount']?.toString() ??
        json['minBuyAmount']?.toString() ??
        rawAmountOut;
    final quote = txData['quote'];
    final xdr = txData['xdr']?.toString() ??
        (quote is Map ? quote['xdr']?.toString() : null);
    final path = txData['pathPayment'];
    return StellarSwapQuote(
      protocol: json['protocol_used']?.toString() ?? 'StellarDex',
      amountIn: json['amount_in']?.toString() ?? '',
      amountOut: rawAmountOut,
      minAmountOut: rawMin,
      unsignedXdr: xdr,
      pathPayment: path is Map ? Map<String, dynamic>.from(path) : null,
    );
  }
}

String formatStellarAssetId(IssuedAsset? asset) =>
    asset == null ? 'XLM' : '${asset.code}:${asset.issuer}';

IssuedAsset? parseStellarIssuedId(String? raw) {
  final text = raw?.trim() ?? '';
  if (text.isEmpty ||
      text.toUpperCase() == 'XLM' ||
      text.toLowerCase() == 'native') {
    return null;
  }
  final parts = text.split(':');
  if (parts.length != 2) throw const FormatException('Invalid Stellar asset');
  return IssuedAsset(parts[0].trim(), parts[1].trim());
}

String formatStroopsDecimal(String raw) {
  final value = BigInt.tryParse(raw.trim());
  if (value == null) return raw;
  final digits = value.abs().toString().padLeft(8, '0');
  final cut = digits.length - 7;
  final whole = digits.substring(0, cut);
  final frac = digits.substring(cut).replaceFirst(RegExp(r'0+$'), '');
  return '${value.isNegative ? '-' : ''}$whole${frac.isEmpty ? '' : '.$frac'}';
}

class StellarSwapService {
  final BridgeService _bridge;

  StellarSwapService({BridgeService? bridge})
    : _bridge = bridge ?? BridgeService();

  Future<StellarSwapQuote?> quoteSameChainSwap({
    required IssuedAsset? sellAsset,
    required IssuedAsset? buyAsset,
    required String amountStroops,
    required String takerAddress,
    int slippageBps = 100,
  }) async {
    final uri = AppEnvironment.swap('/quote').replace(
      queryParameters: {
        'chainId': 'stellar',
        'src': formatStellarAssetId(sellAsset),
        'dst': formatStellarAssetId(buyAsset),
        'amount': amountStroops,
        'taker': takerAddress,
        'slippageBps': slippageBps.toString(),
      },
    );
    final response = await HttpClientService().client.get(uri);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return null;
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) return null;
    return StellarSwapQuote.fromJson(Map<String, dynamic>.from(decoded));
  }

  Future<String?> executeStellarBridgeDeposit({
    required BuildContext context,
    required ReceiveTarget target,
    required BridgeQuote quote,
    required bool Function() current,
    required Future<bool> Function(StellarReview, LedgerParameters) confirm,
  }) async {
    final step = quote.steps.where((s) => s.isStellarTransfer).firstOrNull;
    if (step == null || !step.isStellarTransfer) {
      throw StateError('Bridge deposit is missing required Stellar memo.');
    }
    final asset = parseStellarIssuedId(step.stellarAsset);
    final request = await paymentInput(
      network: target.network,
      address: step.stellarTo!,
      usdc: false,
      asset: asset,
      amount: formatStroopsDecimal(step.stellarAmount!.toString()),
      kind: StellarMemoType.text,
      memo: step.stellarMemo!,
    );
    if (!context.mounted || !current()) return null;

    final session = StellarTransferSession(target, current);
    TransactionProgressController? progress;
    var progressClosed = false;
    try {
      final identity = await session.send(
        context,
        request,
        false,
        confirm,
        onSubmitting: (_) {
          if (!context.mounted) return;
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
                    networkKey: target.network.networkKey,
                  ),
                )
                .whenComplete(() {
                  progressClosed = true;
                  controller.dispose();
                }),
          );
        },
        keepWaiting: () => !progressClosed && context.mounted,
        onProgress: (id, outcome) {
          if (progressClosed || progress == null) return;
          final url = stellarExplorerTxUrl(target.network, id.transactionHash);
          switch (outcome) {
            case StellarSubmissionOutcome.confirmed:
              progress!.setConfirmed(
                reference: id.transactionHash,
                detailsUrl: url,
              );
            case StellarSubmissionOutcome.submitted:
              progress!.setSubmitted(
                reference: id.transactionHash,
                detailsUrl: url,
              );
            case StellarSubmissionOutcome.unknown:
              progress!.setSubmissionUnknown(
                reference: id.transactionHash,
                detailsUrl: url,
              );
            case StellarSubmissionOutcome.failed:
              progress!.setError(
                'Check History before trying again.',
                reference: id.transactionHash,
                detailsUrl: url,
              );
          }
        },
      );
      if (identity != null && quote.requestId.isNotEmpty) {
        unawaited(
          _bridge.submitNearDeposit(
            requestId: quote.requestId,
            txHash: identity.transactionHash,
          ),
        );
      }
      return identity?.transactionHash;
    } finally {
      session.dispose();
    }
  }
}
