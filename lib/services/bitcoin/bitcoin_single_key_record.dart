import 'dart:convert';
import 'dart:typed_data';
import 'package:hex/hex.dart';
import '../../models/bitcoin_account_state.dart';

/// Public metadata for an imported single-key compressed WIF (P2WPKH) account.
class BitcoinSingleKeyMetadata {
  final BitcoinProductNetwork network;
  final String address;
  final String publicKeyHex;

  BitcoinSingleKeyMetadata({
    required this.network,
    required this.address,
    required this.publicKeyHex,
  }) {
    final prefix = network == BitcoinProductNetwork.mainnet ? 'bc1q' : 'tb1q';
    if (!address.startsWith(prefix) ||
        address.length > 90 ||
        !RegExp(r'^[0-9a-f]{66}$').hasMatch(publicKeyHex)) {
      throw const FormatException('Invalid Bitcoin single-key metadata');
    }
  }

  factory BitcoinSingleKeyMetadata.fromJson(Map<String, dynamic> json) =>
      BitcoinSingleKeyMetadata(
        network: BitcoinProductNetwork.fromId(json['network']),
        address: json['address'] is String ? json['address'] as String : '',
        publicKeyHex: json['publicKeyHex'] is String
            ? json['publicKeyHex'] as String
            : '',
      );

  Map<String, dynamic> toJson() => {
    'network': network.id,
    'address': address,
    'publicKeyHex': publicKeyHex,
  };

  @override
  bool operator ==(Object other) =>
      other is BitcoinSingleKeyMetadata &&
      other.network == network &&
      other.address == address &&
      other.publicKeyHex == publicKeyHex;

  @override
  int get hashCode => Object.hash(network, address, publicKeyHex);
}

/// Protected single-key WIF vault record stored under the same serialized
/// `BitcoinAccountStore` queue and removal tombstone rules as HD accounts.
class ProtectedBitcoinSingleKeyRecord {
  final String walletIdentity;
  final BitcoinSingleKeyMetadata metadata;
  final String encryptedVault;
  final Uint8List wrappingKey;

  ProtectedBitcoinSingleKeyRecord({
    required String walletIdentity,
    required this.metadata,
    required this.encryptedVault,
    required this.wrappingKey,
  }) : walletIdentity = walletIdentity.trim().toLowerCase() {
    if (this.walletIdentity.isEmpty ||
        this.walletIdentity.length > 128 ||
        encryptedVault.isEmpty ||
        encryptedVault.length > 4096 ||
        wrappingKey.length != 32) {
      throw const FormatException(
        'Invalid protected Bitcoin single-key record',
      );
    }
  }

  static String storageKey(
    String walletIdentity,
    BitcoinProductNetwork network,
  ) =>
      'bitcoin_single_v1_${Uri.encodeComponent(walletIdentity.trim().toLowerCase())}_${network.id}';

  factory ProtectedBitcoinSingleKeyRecord.decode(String encoded) {
    if (encoded.length > 16384) {
      throw const FormatException('Oversized Bitcoin single-key record');
    }
    final raw = jsonDecode(encoded);
    if (raw is! Map<String, dynamic> ||
        raw['version'] != 1 ||
        raw['walletIdentity'] is! String ||
        raw['encryptedVault'] is! String ||
        raw['wrappingKeyHex'] is! String ||
        raw['metadata'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid Bitcoin single-key record');
    }
    final keyHex = raw['wrappingKeyHex'] as String;
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(keyHex)) {
      throw const FormatException('Invalid Bitcoin single-key wrapping key');
    }
    final metadata = BitcoinSingleKeyMetadata.fromJson(
      raw['metadata'] as Map<String, dynamic>,
    );
    final bytes = Uint8List.fromList(HEX.decode(keyHex));
    try {
      return ProtectedBitcoinSingleKeyRecord(
        walletIdentity: raw['walletIdentity'] as String,
        metadata: metadata,
        encryptedVault: raw['encryptedVault'] as String,
        wrappingKey: bytes,
      );
    } catch (_) {
      bytes.fillRange(0, bytes.length, 0);
      rethrow;
    }
  }

  String encode() => jsonEncode({
    'version': 1,
    'walletIdentity': walletIdentity,
    'metadata': metadata.toJson(),
    'encryptedVault': encryptedVault,
    'wrappingKeyHex': HEX.encode(wrappingKey),
  });

  void dispose() => wrappingKey.fillRange(0, wrappingKey.length, 0);

  @override
  String toString() => 'ProtectedBitcoinSingleKeyRecord(REDACTED)';
}
