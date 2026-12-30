import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../config/app_environment.dart';
import '../../../models/stellar/account.dart';
import '../../../models/stellar/values.dart';
import '../../bridge_service.dart';
import '../../http_client_service.dart';
import '../account/stellar_admission_service.dart';
import '../account/stellar_receive_service.dart';
import 'stellar_bridge_deposit_service.dart';
import 'stellar_intent_service.dart';
import 'stellar_xdr_signing_service.dart';

class StellarSwapQuote {
  final String protocol;
  final String amountIn;
  final String amountOut;
  final String minAmountOut;
  final String? unsignedXdr;
  final bool trustlineRequired;
  final String? trustlineXdr;
  final Map<String, dynamic>? pathPayment;

  const StellarSwapQuote({
    required this.protocol,
    required this.amountIn,
    required this.amountOut,
    required this.minAmountOut,
    this.unsignedXdr,
    this.trustlineRequired = false,
    this.trustlineXdr,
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
    final xdr =
        txData['xdr']?.toString() ??
        (quote is Map ? quote['xdr']?.toString() : null);
    final path = txData['pathPayment'];
    return StellarSwapQuote(
      protocol: json['protocol_used']?.toString() ?? 'StellarDex',
      amountIn: json['amount_in']?.toString() ?? '',
      amountOut: rawAmountOut,
      minAmountOut: rawMin,
      unsignedXdr: xdr,
      trustlineRequired: txData['trustlineRequired'] == true,
      trustlineXdr: txData['trustlineXdr']?.toString(),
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

  /// Executes a same-chain Stellar swap via either Soroswap XDR (inspect ->
  /// confirm -> sign -> `/swap/stellar/execute`) or Horizon `PathPaymentStrictSend`.
  Future<StellarSubmitResult?> executeSameChainSwap({
    required BuildContext context,
    required ReceiveTarget target,
    required StellarSwapQuote quote,
    required IssuedAsset? sellAsset,
    required IssuedAsset? buyAsset,
    required int slippageBps,
    required EnvelopeConfirmFn confirmEnvelope,
    required Future<bool> Function(String summary) confirmPathPayment,
  }) async {
    if (!StellarAdmissionService.canSignExternal(target.network)) {
      throw StateError('Stellar swaps are currently disabled.');
    }
    const xdrSigner = StellarXdrSigningService();
    if (quote.trustlineRequired && (quote.trustlineXdr?.isNotEmpty ?? false)) {
      if (buyAsset == null) {
        throw StateError('Trustline step requires a valid issued buy asset.');
      }
      final trustlineResult = await xdrSigner.inspectSignAndMaybeSubmit(
        evmWallet: target.wallet,
        network: target.network,
        sourceAddress: target.address,
        envelopeBase64: quote.trustlineXdr!,
        mode: StellarEnvelopeMode.trustlineOnly,
        expectedTrustlineAsset: '${buyAsset.code}:${buyAsset.issuer}',
        submit: true,
        submitProvider: 'horizon',
        confirm: confirmEnvelope,
        authContext: context,
        title: 'Enable Asset Trustline',
      );
      if (trustlineResult['status'] ==
          StellarSubmitStatus.pendingUnknown.name) {
        throw StateError(
          'Trustline submission is pending (${trustlineResult['hash']}). Check Activity before swapping.',
        );
      }
      if (!context.mounted) return null;
      final refreshed = await quoteSameChainSwap(
        sellAsset: sellAsset,
        buyAsset: buyAsset,
        amountStroops: quote.amountIn,
        takerAddress: target.address,
        slippageBps: slippageBps,
      );
      if (refreshed == null || refreshed.unsignedXdr == null) {
        throw StateError('Trustline enabled. Refresh quote to complete swap.');
      }
      quote = refreshed;
    }

    if (quote.unsignedXdr != null && quote.unsignedXdr!.isNotEmpty) {
      if (!context.mounted) return null;
      final result = await xdrSigner.inspectSignAndMaybeSubmit(
        evmWallet: target.wallet,
        network: target.network,
        sourceAddress: target.address,
        envelopeBase64: quote.unsignedXdr!,
        mode: StellarEnvelopeMode.soroswapOnly,
        submit: true,
        submitProvider: 'soroswap',
        confirm: confirmEnvelope,
        authContext: context,
        title: 'Review Stellar Swap',
      );
      final hash = result['hash']?.toString() ?? '';
      final statusName = result['status']?.toString();
      return StellarSubmitResult(
        hash: hash,
        status: statusName == StellarSubmitStatus.pendingUnknown.name
            ? StellarSubmitStatus.pendingUnknown
            : StellarSubmitStatus.submitted,
      );
    }

    final pp = quote.pathPayment;
    if (pp == null) {
      throw StateError(
        'Swap quote contains no executable Stellar transaction.',
      );
    }
    if (!context.mounted) return null;
    return executeHorizonPathPaymentSwap(
      context: context,
      target: target,
      quote: quote,
      sellAsset: sellAsset,
      buyAsset: buyAsset,
      pathPayment: pp,
      confirmPathPayment: confirmPathPayment,
    );
  }

  Future<String?> executeStellarBridgeDeposit({
    required BuildContext context,
    required ReceiveTarget target,
    required BridgeQuote quote,
    String? expectedAssetId,
    required bool Function() current,
    required Future<bool> Function(StellarReview, LedgerParameters) confirm,
  }) => executeStellarBridgeDepositTransfer(
    bridge: _bridge,
    context: context,
    target: target,
    quote: quote,
    expectedAssetId: expectedAssetId,
    current: current,
    confirm: confirm,
  );
}
