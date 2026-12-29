import '../../../models/stellar/account.dart';
import '../../../models/stellar/transaction.dart';
import '../../../models/stellar/values.dart';
import '../account/stellar_activation.dart';
import '../account/stellar_reserves.dart';
import '../assets/stellar_asset_verification.dart';

enum OperationBlock {
  invalidAmount,
  unverifiedAsset,
  selfPayment,
  issuerPayment,
  refreshDestination,
  muxedNeedsAccount,
  needsActivation,
  refreshReserve,
  belowMinimum,
}

typedef OperationChoice = ({
  StellarOperation? operation,
  OperationBlock? block,
  BigInt? minimum,
});

/// Selects only the operation. Memo, trustline and source balance checks
/// still apply before an intent can be created.
OperationChoice selectOperation({
  required StellarAssetVerification assets,
  required String source,
  required StellarDestination destination,
  required StellarAccountState evidence,
  required StellarAsset asset,
  required BigInt amount,
  required LedgerParameters? ledger,
  required DateTime now,
}) {
  OperationChoice deny(OperationBlock reason, [BigInt? minimum]) =>
      (operation: null, block: reason, minimum: minimum);
  if (amount <= BigInt.zero || amount > StellarNumbers.maxI64) {
    return deny(OperationBlock.invalidAmount);
  }
  if (!assets.isVerified(asset)) return deny(OperationBlock.unverifiedAsset);
  if (destination.baseAccount == source) {
    return deny(OperationBlock.selfPayment);
  }
  if (asset is IssuedAsset && destination.baseAccount == asset.issuer) {
    return deny(OperationBlock.issuerPayment);
  }
  final observation = switch (evidence) {
    AccountAbsent(:final observedLedger) => observedLedger,
    ActiveStellarAccount(:final observedLedger) => observedLedger,
    AccountUnavailable() => null,
  };
  if (evidence.network != assets.network ||
      evidence.accountId != destination.baseAccount ||
      observation == null ||
      !freshLedger(observation, now, const Duration(seconds: 30))) {
    return deny(OperationBlock.refreshDestination);
  }
  if (evidence is ActiveStellarAccount) {
    return (operation: StellarOperation.payment, block: null, minimum: null);
  }
  if (asset is IssuedAsset) return deny(OperationBlock.needsActivation);
  if (destination.muxedId != null) {
    return deny(OperationBlock.muxedNeedsAccount);
  }
  final minimum = minimumStartingBalance(assets.network, ledger, now: now);
  if (minimum == null) return deny(OperationBlock.refreshReserve);
  if (amount < minimum) return deny(OperationBlock.belowMinimum, minimum);
  return (
    operation: StellarOperation.createAccount,
    block: null,
    minimum: minimum,
  );
}
