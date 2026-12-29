import '../../../models/stellar/account.dart';
import '../../../models/stellar/network.dart';
import '../account/stellar_reserves.dart';

typedef StellarFeeStats = ({
  StellarNetwork network,
  ObservedLedger observedLedger,
  BigInt baseFee,
  BigInt recommended,
  bool stale,
});
typedef StellarFeeQuote = ({
  BigInt perOperation,
  BigInt maximumFee,
  bool confirmHighFee,
  bool warnDelay,
});

/// A null quote requires a new ledger observation before signing.
StellarFeeQuote? quoteFee(
  StellarNetwork network,
  DateTime now, {
  required LedgerParameters? ledger,
  required StellarFeeStats? stats,
  int operations = 1,
}) {
  if (operations < 1 || operations > 100) {
    throw RangeError.range(operations, 1, 100);
  }
  if (ledger?.network != network) ledger = null;
  if (stats?.network != network) stats = null;
  final header =
      ledger != null &&
      freshLedger(ledger.observedLedger, now, const Duration(seconds: 60));
  final current =
      stats != null &&
      freshLedger(stats.observedLedger, now, const Duration(seconds: 60));
  if (!header && !current) return null;
  if (header &&
      current &&
      ledger.observedLedger.sequence == stats.observedLedger.sequence &&
      ledger.baseFeeStroops != stats.baseFee) {
    return null;
  }
  final minimum =
      current &&
          (!header ||
              stats.observedLedger.sequence > ledger.observedLedger.sequence)
      ? stats.baseFee
      : ledger!.baseFeeStroops;
  if (minimum <= BigInt.zero) return null;
  final fee = stats != null && stats.recommended > minimum
      ? stats.recommended
      : minimum;
  final total = checkedStroops(fee * BigInt.from(operations));
  if (total > BigInt.from(0xffffffff)) {
    throw const FormatException('Fee exceeds XDR uint32');
  }
  return (
    perOperation: fee,
    maximumFee: total,
    confirmHighFee: fee > BigInt.from(10000),
    warnDelay:
        stats == null ||
        stats.stale ||
        !freshLedger(stats.observedLedger, now, const Duration(seconds: 30)),
  );
}
