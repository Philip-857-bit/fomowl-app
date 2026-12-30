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
import 'stellar_envelope_policy.dart';

export 'stellar_envelope_policy.dart';

typedef EnvelopeConfirmFn =
    Future<bool> Function(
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
  }) => buildStellarEnvelopePolicy(
    network: network,
    expectedSource: expectedSource,
    mode: mode,
    nowUnixSeconds: nowUnixSeconds,
  );

  Future<({StellarEnvelopeSummaryDto summary, String review})>
  inspectForReview({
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
    final record = await store.read(
      normalizedWallet,
      slot.index,
      generation: gen,
    );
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
    final token = await WalletBackendAuthService().ensureWalletSession(
      walletIdentity,
    );
    try {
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
              'network': network == StellarNetwork.testnet
                  ? 'testnet'
                  : 'pubnet',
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
            ? (decoded['message'] ??
                  decoded['error'] ??
                  'Stellar submit rejected.')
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
