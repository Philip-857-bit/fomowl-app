import '../../../../models/stellar/account.dart';
import '../../../../services/stellar/account/stellar_activation.dart';
import '../../../../services/stellar/account/stellar_receive_service.dart';
import '../../../../services/stellar/account/stellar_reserves.dart';
import '../../../../services/stellar/assets/stellar_pinned_assets.dart';
import '../../../../services/stellar/assets/stellar_trustline_policy.dart';

class StellarReceiveViewModel {
  final ActivationState activation;
  final BigInt? minimum;
  final bool usdc;
  const StellarReceiveViewModel._(this.activation, this.minimum, this.usdc);
  factory StellarReceiveViewModel.from(
    ReceiveTarget target,
    DepositEvidence? evidence,
    DateTime now,
  ) {
    final a = evidence?.account;
    final ledger = switch (a) {
      ActiveStellarAccount(:final observedLedger) => observedLedger,
      AccountAbsent(:final observedLedger) => observedLedger,
      _ => null,
    };
    if (a == null ||
        a.accountId != target.address ||
        a.network != target.network ||
        ledger == null ||
        !freshLedger(ledger, now, const Duration(seconds: 30))) {
      return const StellarReceiveViewModel._(
        ActivationState.activationUnknown,
        null,
        false,
      );
    }
    final state = activationState(a);
    return StellarReceiveViewModel._(
      state,
      state == ActivationState.unactivated
          ? minimumStartingBalance(target.network, evidence!.ledger, now: now)
          : null,
      StellarTrustlinePolicy(
        evidence!.assets,
      ).canReceive(a, pinnedUsdc(target.network)),
    );
  }
}
