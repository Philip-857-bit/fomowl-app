import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../models/stellar/account.dart';
import '../../../models/stellar/network.dart';
import '../../../models/stellar/values.dart';
import '../../../screens/transaction/transaction_processing_screen.dart';
import '../../../src/rust/api/stellar_transaction.dart';
import '../../../utils/sensitive_access_guard.dart';
import '../../bridge_service.dart';
import '../../storage_service.dart';
import '../../wallet_vault_service.dart';
import '../account/stellar_admission_service.dart';
import '../account/stellar_receive_service.dart';
import '../crypto/stellar_native_crypto.dart';
import 'stellar_intent_service.dart';
import 'stellar_payment_input.dart';
import 'stellar_swap_service.dart';
import 'stellar_testnet_session.dart';
import 'stellar_xdr_signing_service.dart';

/// Executes NEAR Intents Stellar bridge deposit transfers with memo validation
/// and shared transaction processing UI.
Future<String?> executeStellarBridgeDepositTransfer({
  required BridgeService bridge,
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
        bridge.submitNearDeposit(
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

/// Signs and submits a Horizon SDEX `PathPaymentStrictSend` swap.
Future<StellarSubmitResult?> executeHorizonPathPaymentSwap({
  required BuildContext context,
  required ReceiveTarget target,
  required StellarSwapQuote quote,
  required IssuedAsset? sellAsset,
  required IssuedAsset? buyAsset,
  required Map<String, dynamic> pathPayment,
  required Future<bool> Function(String summary) confirmPathPayment,
}) async {
  final sendLabel = sellAsset == null
      ? 'XLM'
      : '${sellAsset.code}:${sellAsset.issuer}';
  final buyLabel = buyAsset == null
      ? 'XLM'
      : '${buyAsset.code}:${buyAsset.issuer}';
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
  final evidence = await StellarReceiveService().check(target);
  final account = evidence?.account;
  final ledger = evidence?.ledger;
  if (account is! ActiveStellarAccount || ledger == null) {
    throw StateError('Stellar account state unavailable. Please retry.');
  }
  final pathRaw = pathPayment['path'] is List
      ? pathPayment['path'] as List
      : const [];
  final path = pathRaw
      .whereType<Map>()
      .map(
        (m) => StellarIssuedDto(
          code: m['code'].toString(),
          issuer: m['issuer'].toString(),
        ),
      )
      .toList();
  final nextSeq = account.sequence + BigInt.one;
  final maxTime =
      (ledger.observedLedger.closeTime.millisecondsSinceEpoch ~/ 1000) + 180;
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
  return StellarXdrSigningService.submitSignedEnvelope(
    walletIdentity: normWallet,
    signedBase64: base64Encode(signed.envelope),
    localHashHex: signed.hashHex,
    network: target.network,
    provider: 'horizon',
  );
}
