import 'network.dart';
import 'values.dart';

typedef ObservedLedger = ({int sequence, DateTime closeTime});
typedef LedgerParameters = ({
  StellarNetwork network,
  ObservedLedger observedLedger,
  BigInt baseReserveStroops,
  BigInt baseFeeStroops,
});
typedef CachedValue<T> = ({
  T value,
  DateTime observedAt,
  ObservedLedger observedLedger,
  bool stale,
});

/// Only coherent observations enter the model. Absent accounts have no sequence.
typedef SequenceObservation = ({
  StellarNetwork network,
  String accountId,
  BigInt? sequence,
  ObservedLedger observedLedger,
});

enum TrustlineAuthorization { authorized, maintainLiabilities, unauthorized }

typedef Trustline = ({
  BigInt limit,
  TrustlineAuthorization authorization,
  bool authRequired,
  bool authRevocable,
  bool clawbackEnabled,
});
typedef StellarBalance = ({
  StellarAsset asset,
  BigInt balance,
  BigInt buyingLiabilities,
  BigInt sellingLiabilities,
  Trustline? trustline,
});
typedef StellarSigner = ({String key, int weight, String type});
typedef StellarThresholds = ({int masterWeight, int low, int medium, int high});

sealed class StellarAccountState {
  final StellarNetwork network;
  final String accountId;
  const StellarAccountState(this.network, this.accountId);
}

final class AccountUnavailable extends StellarAccountState {
  const AccountUnavailable(super.network, super.accountId);
}

final class AccountAbsent extends StellarAccountState {
  final ObservedLedger observedLedger;
  const AccountAbsent(super.network, super.accountId, this.observedLedger);
}

final class ActiveStellarAccount extends StellarAccountState {
  final ObservedLedger observedLedger;
  final BigInt sequence;
  final int subentryCount;
  final int numSponsoring;
  final int numSponsored;
  final List<StellarBalance> balances;
  final List<StellarSigner> signers;
  final StellarThresholds thresholds;

  ActiveStellarAccount(
    super.network,
    super.accountId, {
    required this.observedLedger,
    required this.sequence,
    required this.subentryCount,
    required this.numSponsoring,
    required this.numSponsored,
    required Iterable<StellarBalance> balances,
    required Iterable<StellarSigner> signers,
    required this.thresholds,
  }) : balances = List.unmodifiable(balances),
       signers = List.unmodifiable(signers) {
    if (this.balances.where((b) => b.asset is NativeXlm).length != 1 ||
        this.balances.any(
          (b) => (b.asset is IssuedAsset) != (b.trustline != null),
        )) {
      throw const FormatException('Incomplete Stellar balance data');
    }
  }
}
