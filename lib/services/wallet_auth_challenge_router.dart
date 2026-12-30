import 'dart:typed_data';
import 'package:hex/hex.dart';

import '../models/chain.dart';
import '../models/wallet_account.dart';
import 'storage_service.dart';
import 'wallet_standalone_import_service.dart';

/// Routes standalone private-key imports, backend authentication challenges,
/// and non-EVM private-key exports without growing `wallet_service.dart`.
class WalletAuthChallengeRouter {
  WalletAuthChallengeRouter({required StorageService storage})
    : _storage = storage;

  final StorageService _storage;

  Future<Map<String, String>> importStellarKey(
    String secretSeed, {
    String? walletName,
  }) => WalletStandaloneImportService(
    storage: _storage,
  ).importStellarSecretSeed(secretSeed, walletName: walletName);

  Future<Map<String, String>> importBitcoinKey(
    String secretInput, {
    String? walletName,
  }) => WalletStandaloneImportService(
    storage: _storage,
  ).importBitcoinKey(secretInput, walletName: walletName);

  Future<String> signChallenge({
    required String walletAddress,
    required String message,
    required Future<String> Function(String address, String message)
    signEvmMessage,
  }) async {
    final trimmed = walletAddress.trim();
    if (WalletAccount.isStellarAccountAddress(trimmed)) {
      return WalletStandaloneImportService(
        storage: _storage,
      ).signStellarAuthChallenge(trimmed, message);
    }
    if (WalletAccount.isBitcoinAccountAddress(trimmed)) {
      return WalletStandaloneImportService(
        storage: _storage,
      ).signBitcoinAuthChallenge(trimmed, message);
    }
    final sig = await signEvmMessage(trimmed, message);
    return sig.startsWith('0x') ? sig : '0x$sig';
  }

  Future<String?> exportStandaloneSecret(
    WalletAccount account,
    ChainFamily family,
  ) async {
    if (family == ChainFamily.stellar) {
      return WalletStandaloneImportService(
        storage: _storage,
      ).exportStellarSecret(
        account.address,
        account.isStandaloneStellar ? 0 : (account.derivationIndex ?? 0),
      );
    }
    if (family == ChainFamily.bitcoin && account.supportsFamily(family)) {
      return WalletStandaloneImportService(
        storage: _storage,
      ).exportBitcoinSecret(account);
    }
    return null;
  }
}

Uint8List? decodeWalletHexBytes(String? value) {
  final trimmed = value?.trim();
  if (trimmed == null || trimmed.isEmpty || trimmed == '0x') return null;
  final normalized = trimmed.startsWith('0x') ? trimmed.substring(2) : trimmed;
  if (normalized.isEmpty) return null;
  if (normalized.length.isOdd) {
    throw const FormatException(
      'Invalid transaction data hex: expected an even number of characters.',
    );
  }
  if (!RegExp(r'^[0-9a-fA-F]+$').hasMatch(normalized)) {
    throw const FormatException(
      'Invalid transaction data hex: contains non-hex characters.',
    );
  }
  return Uint8List.fromList(HEX.decode(normalized));
}

class DerivedWalletMaterial {
  const DerivedWalletMaterial({
    required this.derivationIndex,
    required this.privateKey,
    required this.evmAddress,
    required this.solanaAddress,
    required this.tronAddress,
    required this.publicKey,
  });

  final int derivationIndex;
  final String privateKey;
  final String evmAddress;
  final String solanaAddress;
  final String tronAddress;
  final String publicKey;

  Map<String, String> toResult() => {
    'address': evmAddress,
    'evmAddress': evmAddress,
    'solanaAddress': solanaAddress,
    'tronAddress': tronAddress,
    'privateKey': privateKey,
    'publicKey': publicKey,
    'derivationIndex': derivationIndex.toString(),
  };
}
