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

typedef StellarHistoryItem = ({
  StellarNetwork network,
  String transactionHash,
  int operationIndex,
  StellarOperation operation,
  int ledger,
  DateTime closeTime,
  bool successful,
  BigInt feeChargedStroops,
  StellarDestination source,
  StellarDestination? destination,
  StellarAsset asset,
  BigInt? amountStroops,
  StellarMemoType memoType,
  String? memoValue,
  String? memoValueBase64,
});
