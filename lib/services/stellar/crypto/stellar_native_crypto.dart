import 'dart:typed_data';
import '../../../models/stellar/values.dart';
import '../../../src/rust/api/stellar_account.dart' as account;
import '../../../src/rust/api/stellar_envelope.dart';
import '../../../src/rust/api/stellar_vault.dart' as vault;
import '../../../src/rust/api/stellar_transaction.dart';

/// Caller owns the seed and wrapping key buffers and authorizes each operation.
final class StellarNativeCrypto {
  const StellarNativeCrypto();
  Future<String> derive(Uint8List seed, int index) {
    RangeError.checkValueInInterval(index, 0, 0x7fffffff);
    return account.deriveStellarAddress(seed: seed, index: index);
  }

  Future<StellarDestination> decode(String address) async {
    final d = await account.stellarDestination(address: address);
    final id = d.muxedId;
    return id == null
        ? StellarDestination.account(d.base)
        : StellarDestination.muxed(address, d.base, id);
  }

  Future<String> mux(String base, String id) =>
      account.stellarMuxedAddress(base: base, id: id);
  Future<vault.SealedStellarAccountDto> seal(
    Uint8List seed,
    int index,
    Uint8List key,
  ) {
    RangeError.checkValueInInterval(index, 0, 0x7fffffff);
    return vault.sealStellarSeedAccount(
      seed: seed,
      index: index,
      wrappingKey: key,
    );
  }

  Future<vault.SealedStellarAccountDto> sealSecretSeed(
    String secretSeed,
    Uint8List key,
  ) => vault.sealStellarSecretSeed(
    secretSeed: secretSeed.trim(),
    wrappingKey: key,
  );

  Future<String> exportSecret(
    String address,
    String encryptedVault,
    Uint8List key,
  ) => vault.exportStellarVaultSecret(
    address: address,
    encryptedVault: encryptedVault,
    wrappingKey: key,
  );

  Future<String> signAuthChallenge({
    required String address,
    required String encryptedVault,
    required Uint8List key,
    required String message,
  }) async {
    final signer = await vault.openStellarVault(
      address: address,
      encryptedVault: encryptedVault,
      wrappingKey: key,
    );
    try {
      return await signer.signAuthChallenge(message: message);
    } finally {
      try {
        await signer.lock();
      } finally {
        signer.dispose();
      }
    }
  }

  Future<void> verifyVault(
    String address,
    String encryptedVault,
    Uint8List key,
  ) async {
    final signer = await vault.openStellarVault(
      address: address,
      encryptedVault: encryptedVault,
      wrappingKey: key,
    );
    try {
      await signer.lock();
    } finally {
      signer.dispose();
    }
  }

  /// Opens a single-purpose signer for exactly one authorized transaction.
  Future<SignedStellarDto> sign({
    required bool Function() authorizationStillValid,
    required StellarIntentDto intent,
    required String encryptedVault,
    required Uint8List key,
    required String refreshedSequence,
    required String ledgerCloseTime,
  }) async {
    void checkAccess() {
      if (!authorizationStillValid()) {
        throw StateError('Stellar authorization revoked');
      }
    }

    checkAccess();
    late final SignedStellarDto signed;
    final signer = await vault.openStellarVault(
      address: intent.source,
      encryptedVault: encryptedVault,
      wrappingKey: key,
    );
    try {
      checkAccess();
      signed = await signer.signTransaction(
        intent: intent,
        refreshedSequence: refreshedSequence,
        ledgerCloseTime: ledgerCloseTime,
      );
    } finally {
      try {
        await signer.lock();
      } finally {
        signer.dispose();
      }
    }
    checkAccess();
    return signed;
  }

  /// Single-parser envelope inspection against an explicit allowlist policy.
  Future<StellarEnvelopeSummaryDto> inspectEnvelope({
    required Uint8List envelopeXdr,
    required StellarEnvelopePolicyDto policy,
  }) => inspectStellarEnvelopeXdr(envelopeXdr: envelopeXdr, policy: policy);

  /// Signs a previously inspected external V1 envelope strictly matching
  /// [expectedHashHex] and [policy]. Opens a single-purpose handle and wipes it.
  Future<SignedStellarDto> signInspectedEnvelope({
    required bool Function() authorizationStillValid,
    required String sourceAddress,
    required Uint8List envelopeXdr,
    required String expectedHashHex,
    required StellarEnvelopePolicyDto policy,
    required String encryptedVault,
    required Uint8List key,
  }) async {
    void checkAccess() {
      if (!authorizationStillValid()) {
        throw StateError('Stellar authorization revoked');
      }
    }

    checkAccess();
    late final SignedStellarDto signed;
    final signer = await vault.openStellarVault(
      address: sourceAddress,
      encryptedVault: encryptedVault,
      wrappingKey: key,
    );
    try {
      checkAccess();
      signed = await signer.signInspectedEnvelopeXdr(
        envelopeXdr: envelopeXdr,
        expectedHashHex: expectedHashHex,
        policy: policy,
      );
    } finally {
      try {
        await signer.lock();
      } finally {
        signer.dispose();
      }
    }
    checkAccess();
    return signed;
  }
}
