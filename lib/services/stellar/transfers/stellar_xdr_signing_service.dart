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
import '../../wallet_vault_service.dart';
import '../crypto/stellar_native_crypto.dart';

/// Pinned Soroswap router/aggregator contract IDs allowed for same-chain swaps.
const Map<StellarNetwork, Set<String>> pinnedSoroswapRouters = {
  StellarNetwork.pubnet: {
    'CARVQXFP4JF5ELLXUMQ6DALR346YVGBMQOHB4ENA7SSVXAYABXLBDDC4',
  },
  StellarNetwork.testnet: {},
};

final _unsafeDisplayChars = RegExp(
  r'[\u0000-\u001F\u007F\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]',
);

/// Strips ASCII control and Unicode bidirectional override/isolate characters
/// before showing untrusted memo, symbol, or contract string arguments.
String sanitizeStellarDisplayText(String raw) =>
    raw.replaceAll(_unsafeDisplayChars, '');

/// Enforces host-side Stellar signing rules on top of `owllet-core`'s summary:
/// reject unrecognized Soroban args, permit only `InvokeContract` host calls,
/// and pin Soroswap envelopes to verified router contracts.
void validateHostEnvelopeSummary(
  StellarEnvelopeSummaryDto summary, {
  required StellarNetwork network,
  required bool soroswapOnly,
}) {
  if (summary.hasUnrecognizedArgs) {
    throw StateError('Transaction contains unrecognized Soroban arguments.');
  }
  final allowedRouters = pinnedSoroswapRouters[network] ?? const <String>{};
  for (final op in summary.operations) {
    if (op.kind != 'InvokeHostFunction') continue;
    if (op.hostFunctionKind != 'InvokeContract') {
      throw StateError('Only Soroban InvokeContract calls are permitted.');
    }
    if (soroswapOnly) {
      final addr = op.contractAddress?.trim() ?? '';
      if (!allowedRouters.contains(addr)) {
        throw StateError('Contract address is not a pinned Soroswap router.');
      }
    }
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
  final feeXlm = (summary.fee / 1e7).toStringAsFixed(7).replaceFirst(
    RegExp(r'\.?0+$'),
    '',
  );
  final buf = StringBuffer()
    ..writeln(title)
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
    buf.writeln('\nOp ${i + 1}: ${op.kind}');
    if (op.destination != null) buf.writeln('  To: ${op.destination}');
    if (op.asset != null) buf.writeln('  Asset: ${op.asset}');
    if (op.amount != null) buf.writeln('  Amount: ${op.amount} stroops');
    if (op.destAsset != null) buf.writeln('  Dest asset: ${op.destAsset}');
    if (op.destMin != null) buf.writeln('  Min out: ${op.destMin} stroops');
    if (op.sendMax != null) buf.writeln('  Max send: ${op.sendMax} stroops');
    if (op.destAmount != null) {
      buf.writeln('  Dest amount: ${op.destAmount} stroops');
    }
    if (op.contractAddress != null) {
      buf.writeln('  Contract: ${op.contractAddress}');
    }
    if (op.contractFunction != null) {
      buf.writeln(
        '  Call: ${sanitizeStellarDisplayText(op.contractFunction!)}',
      );
    }
    for (final arg in op.contractArgsDisplay) {
      buf.writeln('    arg: ${sanitizeStellarDisplayText(arg)}');
    }
    for (final auth in op.sorobanAuth) {
      final who = auth.usesSourceAccount
          ? 'SourceAccount'
          : (auth.signerAddress ?? 'Unknown');
      buf.writeln('  Auth ($who):');
      for (final inv in auth.invocations) {
        final pad = '    ${'  ' * inv.depth}';
        final fn = sanitizeStellarDisplayText(inv.functionName ?? inv.kind);
        buf.writeln('$pad$fn @ ${inv.contractAddress ?? '-'}');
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
/// Stellar XDR envelopes via `owllet-core` v0.3.1's two-step API.
class StellarXdrSigningService {
  const StellarXdrSigningService({this.crypto = const StellarNativeCrypto()});
  final StellarNativeCrypto crypto;

  static StellarEnvelopePolicyDto buildPolicy({
    required StellarNetwork network,
    required String expectedSource,
    required bool soroswapOnly,
    int? nowUnixSeconds,
  }) {
    final now = nowUnixSeconds ?? DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    return StellarEnvelopePolicyDto(
      network: network == StellarNetwork.testnet
          ? StellarNetworkDto.testnet
          : StellarNetworkDto.pubnet,
      expectedSource: expectedSource,
      maxFee: soroswapOnly ? 20000000 : 5000000,
      maxOperations: 10,
      allowedOps: soroswapOnly
          ? const [
              StellarAllowedOpDto.invokeHostFunction,
              StellarAllowedOpDto.extendFootprintTtl,
              StellarAllowedOpDto.restoreFootprint,
              StellarAllowedOpDto.pathPaymentStrictSend,
              StellarAllowedOpDto.changeTrust,
            ]
          : const [
              StellarAllowedOpDto.createAccount,
              StellarAllowedOpDto.payment,
              StellarAllowedOpDto.pathPaymentStrictSend,
              StellarAllowedOpDto.pathPaymentStrictReceive,
              StellarAllowedOpDto.changeTrust,
              StellarAllowedOpDto.invokeHostFunction,
            ],
      requireTxSource: true,
      requireTimeBounds: true,
      nowUnix: BigInt.from(now),
      maxValiditySecs: BigInt.from(soroswapOnly ? 600 : 3600),
      allowV2Preconditions: false,
    );
  }

  Future<Map<String, dynamic>> inspectSignAndMaybeSubmit({
    required String evmWallet,
    required StellarNetwork network,
    required String sourceAddress,
    required String envelopeBase64,
    required bool soroswapOnly,
    required bool submit,
    required String submitProvider,
    required EnvelopeConfirmFn confirm,
    BuildContext? authContext,
    String title = 'Review Stellar Transaction',
  }) async {
    final Uint8List xdrBytes = base64Decode(envelopeBase64.trim());
    final policy = buildPolicy(
      network: network,
      expectedSource: sourceAddress,
      soroswapOnly: soroswapOnly,
    );
    final summary = await crypto.inspectEnvelope(
      envelopeXdr: xdrBytes,
      policy: policy,
    );
    validateHostEnvelopeSummary(
      summary,
      network: network,
      soroswapOnly: soroswapOnly,
    );
    final approved = await confirm(
      summary,
      formatEnvelopeReview(summary, title: title),
    );
    if (!approved) throw StateError('User rejected the Stellar transaction.');
    if (authContext != null) {
      if (!authContext.mounted ||
          !await SensitiveAccessGuard.verify(
            authContext,
            reason: 'Authenticate to sign this Stellar transaction.',
            requireTwoFactor: false,
          )) {
        throw StateError('Authentication cancelled.');
      }
    }

    final normalizedWallet = evmWallet.trim().toLowerCase();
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
    final txHash = await submitSignedEnvelope(
      signedBase64: signedB64,
      network: network,
      provider: submitProvider,
    );
    return {'signedXDR': signedB64, 'hash': txHash};
  }

  static Future<String> submitSignedEnvelope({
    required String signedBase64,
    required StellarNetwork network,
    required String provider,
  }) async {
    final response = await HttpClientService().client.post(
      AppEnvironment.swap('/stellar/execute'),
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode({
        'signedXdr': signedBase64,
        'network': network == StellarNetwork.testnet ? 'testnet' : 'pubnet',
        'provider': provider,
      }),
    );
    final decoded = jsonDecode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final msg = decoded is Map
          ? (decoded['message'] ?? decoded['error'] ?? 'Stellar submit failed')
          : 'Stellar submit failed';
      throw StateError(msg.toString());
    }
    final hash = decoded is Map ? decoded['hash']?.toString() : null;
    if (hash == null || hash.isEmpty) {
      throw StateError('Stellar submit response missing transaction hash.');
    }
    return hash;
  }
}
