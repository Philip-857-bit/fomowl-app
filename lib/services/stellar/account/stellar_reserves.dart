import '../../../models/stellar/account.dart';
import '../../../models/stellar/network.dart';
import '../../../models/stellar/values.dart';

enum SpendabilityState { spendable, reserveOnly, spendabilityUnknown }

bool freshLedger(ObservedLedger ledger, DateTime now, Duration limit) {
  final age = now.difference(ledger.closeTime);
  return ledger.sequence > 0 && !age.isNegative && age <= limit;
}

BigInt? freshBaseReserve(
  StellarNetwork network,
  LedgerParameters? params,
  DateTime now,
) {
  if (params == null ||
      params.network != network ||
      !freshLedger(params.observedLedger, now, const Duration(seconds: 60)) ||
      params.baseReserveStroops <= BigInt.zero ||
      params.baseReserveStroops > StellarNumbers.maxI64) {
    return null;
  }
  return params.baseReserveStroops;
}

BigInt checkedStroops(BigInt amount) {
  if (amount.isNegative || amount > StellarNumbers.maxI64) {
    throw const FormatException('Stroops outside signed 64-bit range');
  }
  return amount;
}

final class StellarReserves {
  final BigInt total;
  final BigInt minimum;
  final BigInt spendable;
  final BigInt sellingLiabilities;
  final bool externallySponsored;
  const StellarReserves._(
    this.total,
    this.minimum,
    this.spendable,
    this.sellingLiabilities,
    this.externallySponsored,
  );

  /// A missing value means refresh is required. Never present it as a zero.
  static StellarReserves? compute(
    StellarAccountState account,
    LedgerParameters? params, {
    required DateTime now,
  }) {
    if (account is! ActiveStellarAccount ||
        !freshLedger(
          account.observedLedger,
          now,
          const Duration(seconds: 30),
        )) {
      return null;
    }
    final base = freshBaseReserve(account.network, params, now);
    if (base == null) return null;
    final counts = [
      account.subentryCount,
      account.numSponsoring,
      account.numSponsored,
    ];
    if (counts.any((n) => n < 0 || n > 0xffffffff)) return null;
    final units =
        2 +
        account.subentryCount +
        account.numSponsoring -
        account.numSponsored;
    if (units < 0) return null;
    final minimum = checkedStroops(base * BigInt.from(units));
    final xlm = account.balances.singleWhere((b) => b.asset is NativeXlm);
    final total = checkedStroops(xlm.balance);
    final selling = checkedStroops(xlm.sellingLiabilities);
    final free = total - minimum - selling;
    return StellarReserves._(
      total,
      minimum,
      free.isNegative ? BigInt.zero : free,
      selling,
      account.numSponsored > 0,
    );
  }
}

extension StellarSpendability on StellarReserves? {
  SpendabilityState get state => switch (this?.spendable) {
    null => SpendabilityState.spendabilityUnknown,
    final amount when amount == BigInt.zero => SpendabilityState.reserveOnly,
    _ => SpendabilityState.spendable,
  };
}

BigInt spendableAsset(StellarBalance balance) {
  final free =
      checkedStroops(balance.balance) -
      checkedStroops(balance.sellingLiabilities);
  return free.isNegative ? BigInt.zero : free;
}

BigInt receiveCapacity(StellarBalance balance) {
  final line = balance.trustline;
  if (line == null) throw ArgumentError('Issued asset required');
  final space =
      checkedStroops(line.limit) -
      checkedStroops(balance.balance) -
      checkedStroops(balance.buyingLiabilities);
  return space.isNegative ? BigInt.zero : space;
}
