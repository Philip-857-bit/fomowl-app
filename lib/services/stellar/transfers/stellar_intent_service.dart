import 'dart:math';
import '../../../models/stellar/account.dart';
import '../../../models/stellar/transaction.dart';
import '../../../models/stellar/values.dart';
import '../account/stellar_reserves.dart';
import '../assets/stellar_asset_verification.dart';
import 'stellar_fee_policy.dart';
import 'stellar_memo_policy.dart';
import 'stellar_operation_selector.dart';
import 'stellar_send_gate.dart';

typedef StellarEvidence = ({
  ActiveStellarAccount source,
  StellarAccountState? recipient,
  LedgerParameters ledger,
  StellarFeeStats? fees,
  StellarAssetVerification assets,
  MemoFlag flag,
  ObservedLedger? memoObservation,
});

typedef StellarReview = ({
  StellarTransactionIntent intent,
  MemoFlag? flag,
  bool highFee,
  bool warnDelay,
  bool duplicate,
});

/// Value equality across fresh decodes, including the muxed routing ID.
bool needsReconfirmation(StellarReview a, StellarReview b) {
  Object fields(StellarReview review) {
    final i = review.intent;
    final s = i.summary;
    final d = s.destination;
    return (
      i.intentId,
      i.network,
      i.source,
      i.sequence,
      i.feePerOperation,
      i.confirmedMaxFee,
      i.maxTime,
      s.operation,
      s.asset,
      s.amountOrLimit,
      d?.address,
      d?.baseAccount,
      d?.muxedId,
      s.memo.type,
      s.memo.value,
      s.memo.origin,
      review.flag,
      review.highFee,
      review.warnDelay,
      review.duplicate,
    );
  }

  return fields(a) != fields(b);
}

class StellarMemoBlocked extends StateError {
  final MemoBlock reason;
  StellarMemoBlocked(this.reason) : super('Stellar memo blocked');
}

class StellarIntentService {
  static String newId() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String group(int start, int end) => bytes
        .sublist(start, end)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${group(0, 4)}-${group(4, 6)}-${group(6, 8)}-'
        '${group(8, 10)}-${group(10, 16)}';
  }

  /// Call only within SourceLock. Preserve the confirmed expiry across refreshes.
  StellarReview review({
    required String intentId,
    required StellarSummary request,
    required StellarEvidence evidence,
    required DateTime now,
    required bool acknowledgedNoMemo,
    required bool duplicate,
    BigInt? maxTime,
  }) {
    final e = evidence;
    final n = e.source.network;
    final ledger = e.ledger;
    final close = BigInt.from(
      ledger.observedLedger.closeTime.millisecondsSinceEpoch ~/ 1000,
    );
    final expiry = maxTime ?? close + BigInt.from(300);
    if (intentId.isEmpty ||
        ledger.network != n ||
        e.assets.network != n ||
        !freshLedger(ledger.observedLedger, now, const Duration(seconds: 60)) ||
        !freshLedger(
          e.source.observedLedger,
          now,
          const Duration(seconds: 30),
        ) ||
        expiry <= close ||
        expiry - close > BigInt.from(300) ||
        expiry <= BigInt.from(now.millisecondsSinceEpoch ~/ 1000)) {
      throw StateError('Stale or mismatched Stellar evidence');
    }
    final fee = quoteFee(n, now, ledger: ledger, stats: e.fees);
    if (fee == null) throw StateError('Stellar fee unavailable');
    final d = request.destination;
    var op = request.operation;
    MemoFlag? flag;
    if (op != StellarOperation.changeTrust) {
      if (d == null || e.recipient == null) {
        throw StateError('Destination unavailable');
      }
      final selected = selectOperation(
        assets: e.assets,
        source: e.source.accountId,
        destination: d,
        evidence: e.recipient!,
        asset: request.asset,
        amount: request.amountOrLimit,
        ledger: ledger,
        now: now,
      );
      if (selected.operation == null) {
        throw StateError('Operation blocked: ${selected.block}');
      }
      op = selected.operation!;
      if (op == StellarOperation.payment && d.muxedId == null) flag = e.flag;
      final decision = op == StellarOperation.payment
          ? paymentMemo(
              destination: d,
              inputs: [request.memo],
              flag: e.flag,
              observation: e.memoObservation,
              now: now,
              acknowledged: acknowledgedNoMemo,
            )
          : mergeMemos(d, [request.memo]);
      if (decision.block != null) {
        throw StellarMemoBlocked(decision.block!);
      }
    } else if (d != null || request.memo.type != StellarMemoType.none) {
      throw StateError('Invalid trustline fields');
    }
    final summary = (
      operation: op,
      destination: d,
      asset: request.asset,
      amountOrLimit: request.amountOrLimit,
      memo: request.memo,
    );
    final gate = checkSend(
      assets: e.assets,
      source: e.source,
      intent: summary,
      ledger: ledger,
      maximumFee: fee.maximumFee,
      now: now,
      recipient: e.recipient,
    );
    if (!gate.allowed) {
      throw StateError(
        'Stellar send blocked: ${gate.block ?? gate.lineBlock ?? gate.operationBlock}',
      );
    }
    final intent = (
      intentId: intentId,
      network: n,
      source: e.source.accountId,
      sequence: e.source.sequence + BigInt.one,
      feePerOperation: fee.perOperation,
      confirmedMaxFee: fee.maximumFee,
      maxTime: expiry,
      summary: summary,
    );
    return (
      intent: intent,
      flag: flag,
      highFee: fee.confirmHighFee,
      warnDelay: fee.warnDelay,
      duplicate: duplicate,
    );
  }
}
