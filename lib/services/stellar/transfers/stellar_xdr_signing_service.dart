import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/widgets.dart';
import '../../../config/app_environment.dart';
import '../../../models/stellar/network.dart';
import '../../../src/rust/api/stellar_envelope.dart';
import '../../../src/rust/api/stellar_transaction.dart';
import '../../../utils/sensitive_access_guard.dart';
import '../../http_client_service.dart';
import '../../storage_service.dart';
import '../../wallet_backend_auth_service.dart';
import '../../wallet_vault_service.dart';
import '../account/stellar_admission_service.dart';
import '../crypto/stellar_native_crypto.dart';

/// Pinned Soroswap router/aggregator contract IDs allowed for same-chain swaps.
const Map<StellarNetwork, Set<String>> pinnedSoroswapRouters = {
  StellarNetwork.pubnet: {
    'CARVQXFP4JF5ELLXUMQ6DALR346YVGBMQOHB4ENA7SSVXAYABXLBDDC4',
  },
  StellarNetwork.testnet: {},
};

enum StellarEnvelopeMode { general, soroswapOnly, trustlineOnly }

enum StellarSubmitStatus { submitted, pendingUnknown }

class StellarSubmitResult {
  const StellarSubmitResult({required this.hash, required this.status});
  final String hash;
  final StellarSubmitStatus status;
}

final _unsafeDisplayChars = RegExp(
  r'[\u0000-\u001F\u007F-\u009F\u061C\u200B-\u200F\u2028-\u202E\u2060-\u206F\uFEFF]',
);

/// Strips ASCII/C1 controls, zero-width chars, line/paragraph separators, and
/// Unicode bidirectional override/isolate characters from untrusted text.
String sanitizeStellarDisplayText(String raw) =>
    raw.replaceAll(_unsafeDisplayChars, '');

/// Enforces host-side Stellar signing rules on top of `owllet-core`'s summary.
void validateHostEnvelopeSummary(
  StellarEnvelopeSummaryDto summary, {
  required StellarNetwork network,
  StellarEnvelopeMode mode = StellarEnvelopeMode.general,
  String? expectedTrustlineAsset,
}) {
  if (summary.hasUnrecognizedArgs) {
    throw StateError('Transaction contains unrecognized Soroban arguments.');
  }
  if (mode == StellarEnvelopeMode.trustlineOnly) {
    if (summary.operations.length != 1) {
      throw StateError('Trustline transaction must contain exactly one operation.');
    }
    final op = summary.operations.single;
    if (op.kind != 'ChangeTrust') {
      throw StateError('Trustline transaction must be a ChangeTrust operation.');
    }
    if (expectedTrustlineAsset == null ||
        expectedTrustlineAsset.trim().isEmpty ||
        op.asset != expectedTrustlineAsset.trim()) {
      throw StateError('Trustline asset does not match the quoted buy asset.');
    }
    final limit = BigInt.tryParse(op.amount ?? '') ?? BigInt.zero;
    if (limit <= BigInt.zero) {
      throw StateError('Trustline limit must be positive.');
    }
    return;
  }

  final allowedRouters = pinnedSoroswapRouters[network] ?? const <String>{};
  var sawSorobanCall = false;
  for (final op in summary.operations) {
    if (op.kind == 'InvokeHostFunction') {
      if (op.hostFunctionKind != 'InvokeContract') {
        throw StateError('Only Soroban InvokeContract calls are permitted.');
      }
      sawSorobanCall = true;
      if (mode == StellarEnvelopeMode.soroswapOnly) {
        final addr = op.contractAddress?.trim() ?? '';
        if (!allowedRouters.contains(addr)) {
          throw StateError('Contract address is not a pinned Soroswap router.');
        }
      }
      for (final auth in op.sorobanAuth) {
        for (final inv in auth.invocations) {
          if (inv.kind != 'InvokeContract') {
            throw StateError('Disallowed Soroban auth invocation kind.');
          }
          if (mode == StellarEnvelopeMode.soroswapOnly &&
              inv.depth == 0 &&
              auth.usesSourceAccount &&
              !allowedRouters.contains(inv.contractAddress?.trim() ?? '')) {
            throw StateError('Soroban auth root is not a pinned Soroswap router.');
          }
        }
      }
    } else if (mode == StellarEnvelopeMode.soroswapOnly &&
        op.kind == 'PathPaymentStrictSend' &&
        op.destination != summary.txSource) {
      throw StateError('Swap path payment must return funds to the signer.');
    }
  }
  if (mode == StellarEnvelopeMode.soroswapOnly && !sawSorobanCall) {
    throw StateError('Soroswap envelope must invoke a pinned Soroswap router.');
  }
}

/// Builds a human-readable confirmation summary strictly from `owllet-core`'s
/// single-parser envelope summary (never from backend quote claims).
String formatEnvelopeReview(
  StellarEnvelopeSummaryDto summary, {
  required String title,
}) {
  final netLabel = summary.network == StellarNetworkDto.testnet
      ? 'Stellar Testnet'
      : 'Stellar Mainnet';
  final feeXlm = (summary.fee / 1e7)
      .toStringAsFixed(7)
      .replaceFirst(RegExp(r'\.?0+$'), '');
  final buf = StringBuffer()
    ..writeln(sanitizeStellarDisplayText(title))
    ..writeln('Network: $netLabel')
    ..writeln('Max fee: $feeXlm XLM')
    ..writeln('Sequence: ${summary.sequence}');
  if (summary.memoKind != StellarMemoKindDto.none &&
      (summary.memoValue?.isNotEmpty ?? false)) {
    buf.writeln(
      'Memo (${summary.memoKind.name}): ${sanitizeStellarDisplayText(summary.memoValue!)}',
    );
  }
  for (var i = 0; i < summary.operations.length; i++) {
    final op = summary.operations[i];
    buf.writeln('\nOp ${i + 1}: ${sanitizeStellarDisplayText(op.kind)}');
    if (op.destination != null) {
      buf.writeln('  To: ${sanitizeStellarDisplayText(op.destination!)}');
    }
    if (op.asset != null) {
      buf.writeln('  Asset: ${sanitizeStellarDisplayText(op.asset!)}');
    }
    if (op.amount != null) buf.writeln('  Amount: ${op.amount} stroops');
    if (op.destAsset != null) {
      buf.writeln('  Dest asset: ${sanitizeStellarDisplayText(op.destAsset!)}');
    }
    if (op.destMin != null) buf.writeln('  Min out: ${op.destMin} stroops');
    if (op.sendMax != null) buf.writeln('  Max send: ${op.sendMax} stroops');
    if (op.destAmount != null) {
      buf.writeln('  Dest amount: ${op.destAmount} stroops');
    }
    if (op.contractAddress != null) {
      buf.writeln('  Contract: ${sanitizeStellarDisplayText(op.contractAddress!)}');
    }
    if (op.contractFunction != null) {
      buf.writeln('  Call: ${sanitizeStellarDisplayText(op.contractFunction!)}');
    }
    for (final arg in op.contractArgsDisplay) {
      buf.writeln('    arg: ${sanitizeStellarDisplayText(arg)}');
    }
    for (final auth in op.sorobanAuth) {
      final who = auth.usesSourceAccount
          ? 'SourceAccount'
          : sanitizeStellarDisplayText(auth.signerAddress ?? 'Unknown');
      buf.writeln('  Auth ($who):');
      for (final inv in auth.invocations) {
        final pad = '    ${'  ' * inv.depth}';
        final fn = sanitizeStellarDisplayText(inv.functionName ?? inv.kind);
        final target = sanitizeStellarDisplayText(inv.contractAddress ?? '-');
        buf.writeln('$pad$fn @ $target');
        for (final arg in inv.argsDisplay) {
          buf.writeln('$pad  arg: ${sanitizeStellarDisplayText(arg)}');
        }
      }
    }
  }
  return buf.toString().trimRight();
}

typedef EnvelopeConfirmFn = Future<bool> Function(
  StellarEnvelopeSummaryDto summary,
  String formattedReview,
);

/// Inspects, validates, confirms, signs, and optionally broadcasts external
/// Stellar XDR envelopes via `owllet-core`'s two-step API.
class StellarXdrSigningService {
  const StellarXdrSigningService({this.crypto = const StellarNativeCrypto()});
  final StellarNativeCrypto crypto;

  static StellarEnvelopePolicyDto buildPolicy({
    required StellarNetwork network,
    required String expectedSource,
    StellarEnvelopeMode mode = StellarEnvelopeMode.general,
    int? nowUnixSeconds,
  }) {
    final now =
        nowUnixSeconds ?? DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final allowedOps = switch (mode) {
      StellarEnvelopeMode.trustlineOnly => const [
        StellarAllowedOpDto.changeTrust,
      ],
      StellarEnvelopeMode.soroswapOnly => const [
        StellarAllowedOpDto.invokeHostFunction,
        StellarAllowedOpDto.extendFootprintTtl,
        StellarAllowedOpDto.restoreFootprint,
        StellarAllowedOpDto.pathPaymentStrictSend,
      ],
      StellarEnvelopeMode.general => const [
        StellarAllowedOpDto.createAccount,
        StellarAllowedOpDto.payment,
        StellarAllowedOpDto.pathPaymentStrictSend,
        StellarAllowedOpDto.pathPaymentStrictReceive,
        StellarAllowedOpDto.changeTrust,
        StellarAllowedOpDto.invokeHostFunction,
      ],
    };
    return StellarEnvelopePolicyDto(
      network: network == StellarNetwork.testnet
          ? StellarNetworkDto.testnet
          : StellarNetworkDto.pubnet,
      expectedSource: expectedSource,
      maxFee: switch (mode) {
        StellarEnvelopeMode.trustlineOnly => 1000000,
        StellarEnvelopeMode.soroswapOnly => 20000000,
        StellarEnvelopeMode.general => 5000000,
      },
      maxOperations: mode == StellarEnvelopeMode.trustlineOnly ? 1 : 10,
      allowedOps: allowedOps,
      requireTxSource: true,
      requireTimeBounds: true,
      nowUnix: BigInt.from(now),
      maxValiditySecs: BigInt.from(mode == StellarEnvelopeMode.general ? 3600 : 600),
      allowV2Preconditions: false,
    );
  }

  Future<({StellarEnvelopeSummaryDto summary, String review})> inspectForReview({
    required StellarNetwork network,
    required String sourceAddress,
    required String envelopeBase64,
    StellarEnvelopeMode mode = StellarEnvelopeMode.general,
    String? expectedTrustlineAsset,
    String title = 'Review Stellar Transaction',
  }) async {
    if (!StellarAdmissionService.canSignExternal(network)) {
      throw StateError('Stellar is currently disabled.');
    }
    final xdrBytes = base64Decode(envelopeBase64.trim());
    final policy = buildPolicy(
      network: network,
      expectedSource: sourceAddress,
      mode: mode,
    );
    final summary = await crypto.inspectEnvelope(
      envelopeXdr: xdrBytes,
      policy: policy,
    );
    validateHostEnvelopeSummary(
      summary,
      network: network,
      mode: mode,
      expectedTrustlineAsset: expectedTrustlineAsset,
    );
    return (
      summary: summary,
      review: formatEnvelopeReview(summary, title: title),
    );
  }

  Future<Map<String, dynamic>> inspectSignAndMaybeSubmit({
    required String evmWallet,
    required StellarNetwork network,
    required String sourceAddress,
    required String envelopeBase64,
    StellarEnvelopeMode mode = StellarEnvelopeMode.general,
    String? expectedTrustlineAsset,
    required bool submit,
    required String submitProvider,
    required EnvelopeConfirmFn confirm,
    required BuildContext authContext,
    bool skipConfirm = false,
    String title = 'Review Stellar Transaction',
  }) async {
    if (!StellarAdmissionService.canSignExternal(network)) {
      throw StateError('Stellar is currently disabled.');
    }
    final Uint8List xdrBytes = base64Decode(envelopeBase64.trim());
    final policy = buildPolicy(
      network: network,
      expectedSource: sourceAddress,
      mode: mode,
    );
    final summary = await crypto.inspectEnvelope(
      envelopeXdr: xdrBytes,
      policy: policy,
    );
    validateHostEnvelopeSummary(
      summary,
      network: network,
      mode: mode,
      expectedTrustlineAsset: expectedTrustlineAsset,
    );
    if (!skipConfirm) {
      final approved = await confirm(
        summary,
        formatEnvelopeReview(summary, title: title),
      );
      if (!approved) throw StateError('User rejected the Stellar transaction.');
    }
    if (!authContext.mounted ||
        !await SensitiveAccessGuard.verify(
          authContext,
          reason: 'Authenticate to sign this Stellar transaction.',
          requireTwoFactor: false,
        )) {
      throw StateError('Authentication cancelled.');
    }
    if (!StellarAdmissionService.canSignExternal(network)) {
      throw StateError('Stellar was disabled before signing.');
    }

    final normalizedWallet =
        RegExp(r'^G[A-Z2-7]{55}$').hasMatch(evmWallet.trim())
            ? evmWallet.trim()
            : evmWallet.trim().toLowerCase();
    final store = StorageService().stellarAccounts;
    final gen = store.capture(normalizedWallet);
    final session = WalletVaultService.generation;
    final slot = await store.publicStore.read(normalizedWallet, network);
    if (slot == null || slot.gAddress != sourceAddress) {
      throw StateError('Stellar account mismatch.');
    }
    final record = await store.read(normalizedWallet, slot.index, generation: gen);
    if (record == null) throw StateError('Stellar vault unavailable.');

    final SignedStellarDto signed;
    try {
      signed = await crypto.signInspectedEnvelope(
        authorizationStillValid: () =>
            !WalletVaultService.isLocked &&
            WalletVaultService.generation == session,
        sourceAddress: sourceAddress,
        envelopeXdr: xdrBytes,
        expectedHashHex: summary.hashHex,
        policy: policy,
        encryptedVault: record.encryptedVault,
        key: record.wrappingKey,
      );
    } finally {
      record.wipe();
    }

    final signedB64 = base64Encode(signed.envelope);
    if (!submit) {
      return {'signedXDR': signedB64, 'hash': signed.hashHex};
    }
    final result = await submitSignedEnvelope(
      walletIdentity: normalizedWallet,
      signedBase64: signedB64,
      localHashHex: signed.hashHex,
      network: network,
      provider: submitProvider,
    );
    return {
      'signedXDR': signedB64,
      'hash': result.hash,
      'status': result.status.name,
    };
  }

  /// Submits a signed envelope via the authenticated backend relay.
  /// Any 5xx, timeout, transport error, or non-JSON body returns
  /// [StellarSubmitStatus.pendingUnknown] with [localHashHex] so callers never
  /// discard the hash and double-submit.
  static Future<StellarSubmitResult> submitSignedEnvelope({
    required String walletIdentity,
    required String signedBase64,
    required String localHashHex,
    required StellarNetwork network,
    required String provider,
  }) async {
    try {
      final token = await WalletBackendAuthService().ensureWalletSession(
        walletIdentity,
      );
      final response = await HttpClientService().client
          .post(
            AppEnvironment.swap('/stellar/execute'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'walletAddress': walletIdentity,
              'signedXdr': signedBase64,
              'network': network == StellarNetwork.testnet ? 'testnet' : 'pubnet',
              'provider': provider,
            }),
          )
          .timeout(const Duration(seconds: 25));
      if (response.statusCode >= 500 || response.statusCode == 408) {
        return StellarSubmitResult(
          hash: localHashHex,
          status: StellarSubmitStatus.pendingUnknown,
        );
      }
      final dynamic decoded;
      try {
        decoded = jsonDecode(response.body);
      } on FormatException {
        return StellarSubmitResult(
          hash: localHashHex,
          status: StellarSubmitStatus.pendingUnknown,
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final msg = decoded is Map
            ? (decoded['message'] ?? decoded['error'] ?? 'Stellar submit rejected.')
            : 'Stellar submit rejected.';
        throw StateError(msg.toString());
      }
      final hash = decoded is Map ? decoded['hash']?.toString() : null;
      if (hash == null || hash.isEmpty) {
        return StellarSubmitResult(
          hash: localHashHex,
          status: StellarSubmitStatus.pendingUnknown,
        );
      }
      return StellarSubmitResult(
        hash: hash,
        status: StellarSubmitStatus.submitted,
      );
    } on TimeoutException {
      return StellarSubmitResult(
        hash: localHashHex,
        status: StellarSubmitStatus.pendingUnknown,
      );
    } on StateError {
      rethrow;
    } catch (_) {
      return StellarSubmitResult(
        hash: localHashHex,
        status: StellarSubmitStatus.pendingUnknown,
      );
    }
  }
}
