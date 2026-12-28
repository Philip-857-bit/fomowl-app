import '../../../models/stellar/account.dart';
import '../../../models/stellar/values.dart';
import '../account/stellar_reserves.dart';
import 'stellar_asset_verification.dart';

enum TrustlineBlock {
  unverified,
  unavailable,
  absent,
  unauthorized,
  full,
  alreadyExists,
  insufficientXlm,
  balance,
  liabilities,
}

typedef TrustlineDecision = ({
  TrustlineBlock? block,
  BigInt? shortfall,
  BigInt? limit,
});

final class StellarTrustlinePolicy {
  final StellarAssetVerification assets;
  const StellarTrustlinePolicy(this.assets);

  bool canReceive(
    StellarAccountState account,
    StellarAsset asset, {
    BigInt? amount,
  }) {
    if (account is! ActiveStellarAccount ||
        account.network != assets.network ||
        !assets.isVerified(asset) ||
        (amount != null &&
            (amount <= BigInt.zero || amount > StellarNumbers.maxI64))) {
      return false;
    }
    if (asset is NativeXlm) return true;
    final lines = account.balances.where((b) => b.asset == asset);
    if (lines.length != 1) return false;
    final line = lines.single;
    return line.trustline?.authorization == TrustlineAuthorization.authorized &&
        receiveCapacity(line) >= (amount ?? BigInt.one);
  }

  TrustlineDecision change({
    required ActiveStellarAccount account,
    required IssuedAsset asset,
    required bool add,
    required LedgerParameters ledger,
    required BigInt maximumFee,
    required DateTime now,
  }) {
    TrustlineDecision deny(TrustlineBlock reason, [BigInt? shortfall]) =>
        (block: reason, shortfall: shortfall, limit: null);
    if (account.network != assets.network || !assets.isVerified(asset)) {
      return deny(TrustlineBlock.unverified);
    }
    final funds = StellarReserves.compute(account, ledger, now: now);
    if (funds == null ||
        ledger.baseFeeStroops <= BigInt.zero ||
        maximumFee < ledger.baseFeeStroops) {
      return deny(TrustlineBlock.unavailable);
    }
    final lines = account.balances.where((b) => b.asset == asset);
    if (add && lines.isNotEmpty) return deny(TrustlineBlock.alreadyExists);
    if (!add) {
      if (lines.isEmpty) return deny(TrustlineBlock.absent);
      if (lines.length != 1) return deny(TrustlineBlock.unavailable);
      final line = lines.single;
      if (line.balance != BigInt.zero) return deny(TrustlineBlock.balance);
      if (line.sellingLiabilities != BigInt.zero ||
          line.buyingLiabilities != BigInt.zero) {
        return deny(TrustlineBlock.liabilities);
      }
    }
    final cost = checkedStroops(
      maximumFee + (add ? ledger.baseReserveStroops : BigInt.zero),
    );
    if (funds.spendable < cost) {
      return deny(TrustlineBlock.insufficientXlm, cost - funds.spendable);
    }
    return (
      block: null,
      shortfall: null,
      limit: add ? StellarNumbers.maxI64 : BigInt.zero,
    );
  }
}

enum LineStatus { present, absent, unavailable }

TrustlineBlock? destinationLineBlock(
  LineStatus status,
  TrustlineAuthorization? auth,
  BigInt? capacity,
  BigInt amount,
) {
  if (status == LineStatus.unavailable) return TrustlineBlock.unavailable;
  if (status == LineStatus.absent) return TrustlineBlock.absent;
  if (auth == null) return TrustlineBlock.unavailable;
  if (auth != TrustlineAuthorization.authorized) {
    return TrustlineBlock.unauthorized;
  }
  if (capacity == null || capacity.isNegative || amount <= BigInt.zero) {
    return TrustlineBlock.unavailable;
  }
  return amount > capacity ? TrustlineBlock.full : null;
}
