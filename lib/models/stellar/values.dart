/// Decimal strings cross the JSON/FFI boundary. Never parse through double.
final class StellarNumbers {
  StellarNumbers._();
  static final maxI64 = (BigInt.one << 63) - BigInt.one;
  static final maxU64 = (BigInt.one << 64) - BigInt.one;

  static BigInt _unsigned(String raw, BigInt max) {
    if (raw.isEmpty || raw.contains(RegExp('[^0-9]'))) {
      throw const FormatException('Expected unsigned decimal digits');
    }
    final number = BigInt.parse(raw, radix: 10);
    if (number > max) throw const FormatException('Value out of range');
    return number;
  }

  static BigInt stroops(String raw) => _unsigned(raw, maxI64);
  static String id(String raw) => _unsigned(raw, maxU64).toString();
}

sealed class StellarAsset {
  const StellarAsset();
  static const native = NativeXlm._();
}

final class NativeXlm extends StellarAsset {
  const NativeXlm._();
}

final class IssuedAsset extends StellarAsset {
  final String code;
  final String issuer;

  IssuedAsset(this.code, this.issuer) {
    if (!RegExp(r'^[a-zA-Z0-9]{1,12}$').hasMatch(code) || issuer.isEmpty) {
      throw const FormatException('Missing or invalid asset identity');
    }
  }

  @override
  bool operator ==(Object other) =>
      other is IssuedAsset && code == other.code && issuer == other.issuer;
  @override
  int get hashCode => Object.hash(code, issuer);
}

/// Addresses are parsed by the native StrKey codec before construction.
final class StellarDestination {
  final String baseAccount;
  final String address;
  final String? muxedId;
  const StellarDestination.account(this.baseAccount)
    : address = baseAccount,
      muxedId = null;
  StellarDestination.muxed(this.address, this.baseAccount, String id)
    : muxedId = StellarNumbers.id(id);
}

enum StellarMemoType { none, text, id, hash, returnHash }

enum MemoOrigin { manual, qr, paymentRequest, provider }

final class MemoInput {
  final StellarMemoType type;
  final String value;
  final MemoOrigin origin;
  MemoInput(this.type, String raw, this.origin)
    : value = type == StellarMemoType.id ? StellarNumbers.id(raw) : raw {
    if (type == StellarMemoType.none && raw.isNotEmpty) {
      throw const FormatException('Absent memo cannot have a value');
    }
  }
}
