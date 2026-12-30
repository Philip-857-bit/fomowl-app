import '../../../../models/stellar/account.dart';
import '../../../../models/stellar/values.dart';
import '../../../../services/stellar/account/stellar_receive_service.dart';
import '../../../../services/stellar/account/stellar_reserves.dart';
import '../../../../services/stellar/assets/stellar_pinned_assets.dart';
import '../../../../services/stellar/assets/stellar_trustline_policy.dart';
import '../../../../services/stellar/transfers/stellar_fee_policy.dart';

enum SetupState { absent, pending, full, ready }

typedef SetupPreview = ({
  SetupState state,
  String code,
  String displayName,
  String issuer,
  bool clawbackEnabled,
  BigInt? fee,
  BigInt? reserve,
  BigInt? shortfall,
});

SetupPreview? setupPreview(
  ReceiveTarget target,
  DepositEvidence? evidence,
  DateTime now, {
  IssuedAsset? asset,
}) {
  if (evidence == null) return null;
  final n = target.network;
  final a = evidence.account;
  final targetAsset = asset ?? pinnedUsdc(n);
  final meta = stellarAssetMeta(n, targetAsset);
  final displayName = meta?.displayName ?? targetAsset.code;
  final clawback = meta?.clawbackEnabled ?? false;
  if (a is! ActiveStellarAccount ||
      a.network != n ||
      a.accountId != target.address ||
      evidence.assets.network != n ||
      !evidence.assets.isVerified(targetAsset) ||
      !freshLedger(a.observedLedger, now, const Duration(seconds: 30))) {
    return null;
  }
  final lines = a.balances.where((b) => b.asset == targetAsset);
  if (lines.length > 1) return null;
  if (lines.isNotEmpty) {
    final line = lines.single;
    if (line.trustline == null) return null;
    final state =
        line.trustline!.authorization != TrustlineAuthorization.authorized
        ? SetupState.pending
        : receiveCapacity(line) > BigInt.zero
        ? SetupState.ready
        : SetupState.full;
    return (
      state: state,
      code: targetAsset.code,
      displayName: displayName,
      issuer: targetAsset.issuer,
      clawbackEnabled: clawback || line.trustline!.clawbackEnabled,
      fee: null,
      reserve: null,
      shortfall: null,
    );
  }
  final ledger = evidence.ledger;
  if (ledger == null || freshBaseReserve(n, ledger, now) == null) return null;
  final quote = quoteFee(n, now, ledger: ledger, stats: evidence.stats);
  if (quote == null) return null;
  final decision = StellarTrustlinePolicy(evidence.assets).change(
    account: a,
    asset: targetAsset,
    add: true,
    ledger: ledger,
    maximumFee: quote.maximumFee,
    now: now,
  );
  if (decision.block != null &&
      decision.block != TrustlineBlock.insufficientXlm) {
    return null;
  }
  return (
    state: SetupState.absent,
    code: targetAsset.code,
    displayName: displayName,
    issuer: targetAsset.issuer,
    clawbackEnabled: clawback,
    fee: quote.maximumFee,
    reserve: ledger.baseReserveStroops,
    shortfall: decision.shortfall,
  );
}

typedef RemovalPreview = ({
  String code,
  String displayName,
  String issuer,
  bool clawbackEnabled,
  BigInt fee,
  BigInt reclaimedReserve,
  BigInt? shortfall,
  TrustlineBlock? block,
});

RemovalPreview? removalPreview(
  ReceiveTarget target,
  DepositEvidence? evidence,
  DateTime now, {
  IssuedAsset? asset,
}) {
  if (evidence == null) return null;
  final n = target.network;
  final a = evidence.account;
  final targetAsset = asset ?? pinnedUsdc(n);
  final meta = stellarAssetMeta(n, targetAsset);
  final displayName = meta?.displayName ?? targetAsset.code;
  final clawback = meta?.clawbackEnabled ?? false;
  if (a is! ActiveStellarAccount ||
      a.network != n ||
      a.accountId != target.address ||
      evidence.assets.network != n ||
      !evidence.assets.isVerified(targetAsset) ||
      !freshLedger(a.observedLedger, now, const Duration(seconds: 30))) {
    return null;
  }
  final lines = a.balances.where((b) => b.asset == targetAsset);
  if (lines.length != 1) return null;
  final ledger = evidence.ledger;
  if (ledger == null || freshBaseReserve(n, ledger, now) == null) return null;
  final quote = quoteFee(n, now, ledger: ledger, stats: evidence.stats);
  if (quote == null) return null;
  final decision = StellarTrustlinePolicy(evidence.assets).change(
    account: a,
    asset: targetAsset,
    add: false,
    ledger: ledger,
    maximumFee: quote.maximumFee,
    now: now,
  );
  return (
    code: targetAsset.code,
    displayName: displayName,
    issuer: targetAsset.issuer,
    clawbackEnabled:
        clawback || (lines.single.trustline?.clawbackEnabled ?? false),
    fee: quote.maximumFee,
    reclaimedReserve: ledger.baseReserveStroops,
    shortfall: decision.shortfall,
    block: decision.block,
  );
}
