import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../config/app_environment.dart';
import '../../../models/stellar/account.dart';
import '../../../models/stellar/network.dart';
import '../../../models/stellar/values.dart';
import '../../../screens/transaction/transaction_processing_screen.dart';
import '../../../src/rust/api/stellar_transaction.dart';
import '../../../utils/sensitive_access_guard.dart';
import '../../bridge_service.dart';
import '../../http_client_service.dart';
import '../../storage_service.dart';
import '../../wallet_vault_service.dart';
import '../account/stellar_admission_service.dart';
import '../account/stellar_receive_service.dart';
import '../crypto/stellar_native_crypto.dart';
import 'stellar_intent_service.dart';
import 'stellar_payment_input.dart';
import 'stellar_testnet_session.dart';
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
    final xdr = txData['xdr']?.toString() ??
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
      throw StateError('Swap quote contains no executable Stellar transaction.');
    }
    final sendLabel = sellAsset == null ? 'XLM' : '${sellAsset.code}:${sellAsset.issuer}';
    final buyLabel = buyAsset == null ? 'XLM' : '${buyAsset.code}:${buyAsset.issuer}';
    final approved = await confirmPathPayment(
      'Swap ${formatStroopsDecimal(quote.amountIn)} $sendLabel\n'
      'Min receive: ${formatStroopsDecimal(quote.minAmountOut)} $buyLabel\n'
      'Route: Horizon SDEX (PathPaymentStrictSend)',
    );
    if (!approved || !context.mounted) return null;
    if (!await SensitiveAccessGuard.verify(
      context,
      reason: 'Authenticate to sign this Stellar swap.',
      requireTwoFactor: false,
    )) {
      return null;
    }
    final receive = StellarReceiveService();
    final evidence = await receive.check(target);
    final account = evidence?.account;
    final ledger = evidence?.ledger;
    if (account is! ActiveStellarAccount || ledger == null) {
      throw StateError('Stellar account state unavailable. Please retry.');
    }
    final pathRaw = pp['path'] is List ? pp['path'] as List : const [];
    final path = pathRaw
        .whereType<Map>()
        .map((m) => StellarIssuedDto(
              code: m['code'].toString(),
              issuer: m['issuer'].toString(),
            ))
        .toList();
    final nextSeq = account.sequence + BigInt.one;
    final maxTime = (ledger.observedLedger.closeTime.millisecondsSinceEpoch ~/ 1000) + 180;
    final intent = StellarIntentDto(
      network: target.network == StellarNetwork.testnet
          ? StellarNetworkDto.testnet
          : StellarNetworkDto.pubnet,
      source: target.address,
      sequence: nextSeq.toString(),
      feePerOperation: '100',
      confirmedMaxFee: '100000',
      maxTime: maxTime.toString(),
      memoKind: StellarMemoKindDto.none,
      memoValue: '',
      operation: StellarOperationDto(
        kind: StellarOperationKindDto.pathPaymentStrictSend,
        destination: target.address,
        asset: sellAsset == null
            ? null
            : StellarIssuedDto(code: sellAsset.code, issuer: sellAsset.issuer),
        units: quote.amountIn,
        destAsset: buyAsset == null
            ? null
            : StellarIssuedDto(code: buyAsset.code, issuer: buyAsset.issuer),
        destMin: quote.minAmountOut,
        path: path,
      ),
    );
    final normWallet = target.wallet.trim().toLowerCase();
    final store = StorageService().stellarAccounts;
    final gen = store.capture(normWallet);
    final session = WalletVaultService.generation;
    final slot = await store.publicStore.read(normWallet, target.network);
    if (slot == null || slot.gAddress != target.address) {
      throw StateError('Stellar account mismatch.');
    }
    final record = await store.read(normWallet, slot.index, generation: gen);
    if (record == null) throw StateError('Stellar vault unavailable.');
    final SignedStellarDto signed;
    try {
      signed = await const StellarNativeCrypto().sign(
        authorizationStillValid: () =>
            !WalletVaultService.isLocked &&
            WalletVaultService.generation == session,
        intent: intent,
        encryptedVault: record.encryptedVault,
        key: record.wrappingKey,
        refreshedSequence: account.sequence.toString(),
        ledgerCloseTime:
            (ledger.observedLedger.closeTime.millisecondsSinceEpoch ~/ 1000)
                .toString(),
      );
    } finally {
      record.wipe();
    }
    if (!StellarAdmissionService.canSignExternal(target.network)) {
      throw StateError('Stellar swaps were disabled before signing.');
    }
    final result = await StellarXdrSigningService.submitSignedEnvelope(
      walletIdentity: normWallet,
      signedBase64: base64Encode(signed.envelope),
      localHashHex: signed.hashHex,
      network: target.network,
      provider: 'horizon',
    );
    return result;
  }

  Future<String?> executeStellarBridgeDeposit({
    required BuildContext context,
    required ReceiveTarget target,
    required BridgeQuote quote,
    String? expectedAssetId,
    required bool Function() current,
    required Future<bool> Function(StellarReview, LedgerParameters) confirm,
  }) async {
    if (!StellarAdmissionService.canSignExternal(target.network)) {
      throw StateError('Stellar bridge deposits are currently disabled.');
    }
    final step = quote.steps.where((s) => s.isStellarTransfer).firstOrNull;
    if (step == null || !step.isStellarTransfer) {
      throw StateError('Bridge deposit is missing required Stellar memo.');
    }
    final quotedAmount = BigInt.tryParse(quote.amountIn);
    if (quotedAmount == null || step.stellarAmount != quotedAmount) {
      throw StateError(
        'Bridge deposit amount does not match the quoted input amount.',
      );
    }
    final asset = parseStellarIssuedId(step.stellarAsset);
    if (expectedAssetId != null && expectedAssetId.trim().isNotEmpty) {
      final expectedAsset = parseStellarIssuedId(expectedAssetId);
      if (asset != expectedAsset) {
        throw StateError(
          'Bridge deposit asset does not match the quoted origin asset.',
        );
      }
    }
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
