import '../../../models/stellar/account.dart';
import '../../../models/stellar/network.dart';
import 'stellar_reserves.dart';

enum ActivationState {
  addressAvailable,
  active,
  unactivated,
  activationUnknown,
}

/// The caller already has a provisioned address. A null lookup means that
/// no check has finished. Failed checks are represented by AccountUnavailable.
ActivationState activationState(StellarAccountState? lookup) =>
    switch (lookup) {
      null => ActivationState.addressAvailable,
      ActiveStellarAccount() => ActivationState.active,
      AccountAbsent(:final observedLedger) when observedLedger.sequence > 0 =>
        ActivationState.unactivated,
      _ => ActivationState.activationUnknown,
    };

/// Null means the current activation minimum cannot be confirmed.
BigInt? minimumStartingBalance(
  StellarNetwork network,
  LedgerParameters? params, {
  required DateTime now,
}) {
  final base = freshBaseReserve(network, params, now);
  return base == null ? null : checkedStroops(base * BigInt.two);
}
