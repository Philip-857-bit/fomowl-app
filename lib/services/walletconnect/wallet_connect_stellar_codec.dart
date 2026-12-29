import 'dart:convert';
import 'dart:typed_data';

import 'wallet_connect_policy.dart';

/// Injectable native XDR signer. Returning signed XDR (and optional hash when
/// [submit] is true) lets the WalletConnect and Discover bridges fail closed
/// until arbitrary XDR signing is wired into the Rust vault FFI.
typedef StellarXdrSigner =
    Future<Map<String, dynamic>> Function({
      required String xdr,
      required String chainId,
      required String address,
      required bool submit,
    });

/// Pure validation, preview formatting, and payload helpers for Stellar
/// WalletConnect v2 (`stellar:pubnet`, `stellar:testnet`) and Freighter APIs.
class WalletConnectStellarCodec {
  const WalletConnectStellarCodec._();

  static const int maxXdrBytes = 65536;
  static const String pubnetPassphrase =
      'Public Global Stellar Network ; September 2015';
  static const String testnetPassphrase =
      'Test SDF Network ; September 2015';

  static String networkPassphraseForChain(String chainId) =>
      chainId == WalletConnectPolicy.stellarTestnetChain
      ? testnetPassphrase
      : pubnetPassphrase;

  /// Extracts and strictly validates a base64-encoded Stellar XDR envelope from
  /// WalletConnect or Freighter-style request parameters (`Map` or `List`).
  static String extractXdrPayload(dynamic params) {
    String? candidate;
    final values = WalletConnectPolicy.normalizeParams(params);
    if (values.isNotEmpty) {
      final first = values.first;
      if (first is String) {
        candidate = first;
      } else if (first is Map) {
        final raw = first['xdr'] ?? first['transaction'] ?? first['envelope'];
        if (raw is String) {
          candidate = raw;
        }
      }
    }

    final normalized = candidate?.trim() ?? '';
    if (normalized.isEmpty) {
      throw const WalletConnectPolicyException(
        -32602,
        'The Stellar XDR payload is missing.',
      );
    }

    final Uint8List decoded;
    try {
      decoded = base64Decode(normalized);
    } on FormatException {
      throw const WalletConnectPolicyException(
        -32602,
        'The Stellar XDR payload is not valid base64.',
      );
    }

    if (decoded.isEmpty || decoded.length > maxXdrBytes) {
      throw const WalletConnectPolicyException(
        -32602,
        'The Stellar XDR payload length is out of bounds.',
      );
    }
    return normalized;
  }

  static String formatPreview({
    required String method,
    required dynamic params,
  }) {
    final label = method == 'stellar_signAndSubmitXDR'
        ? 'Sign & submit Stellar transaction'
        : 'Sign Stellar transaction';
    try {
      final xdr = extractXdrPayload(params);
      final byteLength = base64Decode(xdr).length;
      final snippet = xdr.length > 24
          ? '${xdr.substring(0, 12)}...${xdr.substring(xdr.length - 12)}'
          : xdr;
      return '$label\nSize: $byteLength bytes\nXDR: $snippet';
    } on WalletConnectPolicyException catch (error) {
      return '$label\n${error.message}';
    }
  }

  static Map<String, String> signedXdrResult(String signedXdr) => {
    'signedXDR': signedXdr,
  };
}
