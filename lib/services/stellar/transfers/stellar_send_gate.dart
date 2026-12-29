import '../../../models/stellar/account.dart';
import '../../../models/stellar/transaction.dart';
import '../../../models/stellar/values.dart';
import '../account/stellar_reserves.dart';
import '../assets/stellar_asset_verification.dart';
import '../assets/stellar_trustline_policy.dart';
import 'stellar_operation_selector.dart';

enum SendBlock {
  sourceUnavailable,
  unsupportedSigners,
  wrongOperation,
  invalidFee,
  invalidDestination,
  sourceLineMissing,
  sourceLineUnauthorized,
  insufficientAsset,
  insufficientXlm,
  invalidTrustlineLimit,
  invalidAmount,
}

/// Preserve individual policy reasons instead of collapsing a failed
/// preflight into a generic insufficient-balance message.
final class SendDecision {
  final SendBlock? block;
  final OperationBlock? operationBlock;
  final TrustlineBlock? lineBlock;
  final BigInt? shortfall;
  final BigInt? minimum;
  const SendDecision._({
    this.block,
    this.operationBlock,
    this.lineBlock,
    this.shortfall,
    this.minimum,
  });
  bool get allowed =>
      block == null && operationBlock == null && lineBlock == null;
}

bool _masterCanSign(ActiveStellarAccount source) {
  final t = source.thresholds;
  if (source.signers.length != 1 ||
      t.masterWeight < 1 ||
      t.masterWeight > 255) {
    return false;
  }
  final signer = source.signers.single;
  return signer.key == source.accountId &&
      signer.weight == t.masterWeight &&
      [t.low, t.medium, t.high].every((n) => n >= 0 && n <= t.masterWeight);
}

/// Financial and signer checks only. Apply the separate memo gate before
/// confirmation and re-run both gates against refreshed evidence before signing.
SendDecision checkSend({
  required StellarAssetVerification assets,
  required StellarAccountState source,
  required StellarSummary intent,
  required LedgerParameters ledger,
  required BigInt maximumFee,
  required DateTime now,
  StellarAccountState? recipient,
}) {
  if (source is! ActiveStellarAccount || source.network != assets.network) {
    return const SendDecision._(block: SendBlock.sourceUnavailable);
  }
  if (!_masterCanSign(source)) {
    return const SendDecision._(block: SendBlock.unsupportedSigners);
  }
  if (ledger.baseFeeStroops <= BigInt.zero ||
      maximumFee < ledger.baseFeeStroops ||
      maximumFee > BigInt.from(0xffffffff)) {
    return const SendDecision._(block: SendBlock.invalidFee);
  }
  final funds = StellarReserves.compute(source, ledger, now: now);
  if (funds == null) {
    return const SendDecision._(block: SendBlock.sourceUnavailable);
  }
  final asset = intent.asset;
  final amount = intent.amountOrLimit;
  final destination = intent.destination;
  if (intent.operation == StellarOperation.changeTrust) {
    if (asset is! IssuedAsset || destination != null) {
      return const SendDecision._(block: SendBlock.wrongOperation);
    }
    if (amount != BigInt.zero && amount != StellarNumbers.maxI64) {
      return const SendDecision._(block: SendBlock.invalidTrustlineLimit);
    }
    final change = StellarTrustlinePolicy(assets).change(
      account: source,
      asset: asset,
      add: amount != BigInt.zero,
      ledger: ledger,
      maximumFee: maximumFee,
      now: now,
    );
    return SendDecision._(lineBlock: change.block, shortfall: change.shortfall);
  }
  if (destination == null || recipient == null) {
    return const SendDecision._(block: SendBlock.invalidDestination);
  }
  final selected = selectOperation(
    assets: assets,
    source: source.accountId,
    destination: destination,
    evidence: recipient,
    asset: asset,
    amount: amount,
    ledger: ledger,
    now: now,
  );
  if (selected.block != null) {
    return SendDecision._(
      operationBlock: selected.block,
      minimum: selected.minimum,
    );
  }
  if (selected.operation != intent.operation) {
    return const SendDecision._(block: SendBlock.wrongOperation);
  }
  if (asset is IssuedAsset) {
    final from = source.balances.where((b) => b.asset == asset);
    if (from.length != 1) {
      return const SendDecision._(block: SendBlock.sourceLineMissing);
    }
    if (from.single.trustline?.authorization !=
        TrustlineAuthorization.authorized) {
      return const SendDecision._(block: SendBlock.sourceLineUnauthorized);
    }
    final available = spendableAsset(from.single);
    if (amount > available) {
      return SendDecision._(
        block: SendBlock.insufficientAsset,
        shortfall: amount - available,
      );
    }
    final to = (recipient as ActiveStellarAccount).balances.where(
      (b) => b.asset == asset,
    );
    if (to.length != 1) {
      return SendDecision._(
        lineBlock: to.isEmpty
            ? TrustlineBlock.absent
            : TrustlineBlock.unavailable,
      );
    }
    final reason = destinationLineBlock(
      LineStatus.present,
      to.single.trustline?.authorization,
      receiveCapacity(to.single),
      amount,
    );
    if (reason != null) return SendDecision._(lineBlock: reason);
  }
  final cost = maximumFee + (asset is NativeXlm ? amount : BigInt.zero);
  if (cost > StellarNumbers.maxI64) {
    return const SendDecision._(block: SendBlock.invalidAmount);
  }
  if (cost > funds.spendable) {
    return SendDecision._(
      block: SendBlock.insufficientXlm,
      shortfall: cost - funds.spendable,
    );
  }
  return const SendDecision._();
}
