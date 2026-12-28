import 'network.dart';
import 'values.dart';

enum StellarOperation { createAccount, payment, changeTrust }

typedef StellarSummary = ({
  StellarOperation operation,
  StellarDestination? destination,
  StellarAsset asset,
  BigInt amountOrLimit,
  MemoInput memo,
});

typedef StellarTransactionIntent = ({
  String intentId,
  StellarNetwork network,
  String source,
  BigInt sequence,
  BigInt feePerOperation,
  BigInt confirmedMaxFee,
  BigInt maxTime,
  StellarSummary summary,
});

/// History carries the base address and optional muxed ID separately.
/// An arbitrary historical operation is never a signable operation.
typedef HistoryAddress = ({String baseAccount, String? muxedId});

typedef StellarHistoryItem = ({
  StellarNetwork network,
  String transactionHash,
  int operationIndex,
  String operation,
  int ledger,
  DateTime closeTime,
  bool successful,
  BigInt feeChargedStroops,
  HistoryAddress source,
  HistoryAddress? destination,
  StellarAsset asset,
  BigInt? amountStroops,
  StellarMemoType memoType,
  String? memoValue,
  String? memoValueBase64,
});
