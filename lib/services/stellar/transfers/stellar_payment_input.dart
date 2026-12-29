import 'dart:convert';
import '../../../models/stellar/network.dart';
import '../../../models/stellar/transaction.dart';
import '../../../models/stellar/values.dart';
import '../assets/stellar_pinned_assets.dart';
import '../crypto/stellar_native_crypto.dart';

BigInt paymentUnits(String value) {
  if (value.length > 20 ||
      !RegExp(r'^[0-9]+(?:[.][0-9]{1,7})?$').hasMatch(value)) {
    throw const FormatException();
  }
  final parts = value.split('.');
  final amount =
      BigInt.parse(parts.first) * BigInt.from(10000000) +
      BigInt.parse((parts.length == 1 ? '' : parts.last).padRight(7, '0'));
  if (amount <= BigInt.zero || amount > StellarNumbers.maxI64) {
    throw const FormatException();
  }
  return amount;
}

MemoInput paymentInputMemo(StellarMemoType kind, String value) {
  if (kind == StellarMemoType.text &&
      (value.isEmpty ||
          utf8.encode(value).length > 28 ||
          utf8.decode(utf8.encode(value)) != value)) {
    throw const FormatException();
  }
  if ((kind == StellarMemoType.hash || kind == StellarMemoType.returnHash) &&
      !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value)) {
    throw const FormatException();
  }
  return MemoInput(kind, value, MemoOrigin.manual);
}

Future<StellarSummary> paymentInput({
  required StellarNetwork network,
  required String address,
  required bool usdc,
  IssuedAsset? asset,
  required String amount,
  required StellarMemoType kind,
  required String memo,
}) async {
  final destination = await const StellarNativeCrypto().decode(address);
  if (destination.muxedId != null && kind != StellarMemoType.none) {
    throw const FormatException();
  }
  return (
    operation: StellarOperation.payment,
    destination: destination,
    asset: asset ?? (usdc ? pinnedUsdc(network) : StellarAsset.native),
    amountOrLimit: paymentUnits(amount),
    memo: paymentInputMemo(kind, memo),
  );
}
