import '../../../models/stellar/account.dart';
import '../../../models/stellar/values.dart';
import '../account/stellar_reserves.dart';

enum MemoFlag { required, notSet, unavailable }

enum MemoBlock {
  conflict,
  muxedWithMemo,
  stale,
  unavailable,
  required,
  emptyText,
  acknowledgement,
}

typedef MemoDecision = ({MemoInput? memo, MemoBlock? block, bool reconfirm});

/// Inputs have already been parsed by the core. An explicit choice resolves
/// a conflict only if it names one of the supplied inputs, including origin.
MemoDecision mergeMemos(
  StellarDestination destination,
  Iterable<MemoInput> inputs, {
  MemoInput? choice,
}) {
  final supplied = inputs.toList();
  final absent = MemoInput(StellarMemoType.none, '', MemoOrigin.manual);
  final first = supplied.firstOrNull ?? absent;
  bool same(MemoInput a, MemoInput b) => a.type == b.type && a.value == b.value;
  if (destination.muxedId != null &&
      supplied.any((m) => m.type != StellarMemoType.none)) {
    return (memo: null, block: MemoBlock.muxedWithMemo, reconfirm: false);
  }
  if (choice != null) {
    final selected = supplied
        .where((m) => m.origin == choice.origin && same(m, choice))
        .firstOrNull;
    if (selected == null) {
      return (memo: null, block: MemoBlock.conflict, reconfirm: false);
    }
    return (memo: selected, block: null, reconfirm: false);
  }
  if (!supplied.every((m) => same(m, first))) {
    return (memo: null, block: MemoBlock.conflict, reconfirm: false);
  }
  return (memo: first, block: null, reconfirm: false);
}

/// Only for payments. A muxed destination supplies its own routing ID.
MemoDecision paymentMemo({
  required StellarDestination destination,
  required Iterable<MemoInput> inputs,
  required MemoFlag flag,
  required ObservedLedger? observation,
  required DateTime now,
  MemoFlag? confirmedFlag,
  MemoInput? choice,
  bool acknowledged = false,
}) {
  final merged = mergeMemos(destination, inputs, choice: choice);
  if (merged.block != null || destination.muxedId != null) return merged;
  final changed = confirmedFlag != null && confirmedFlag != flag;
  MemoDecision result(MemoBlock? block) =>
      (memo: merged.memo, block: block, reconfirm: changed);
  if (flag == MemoFlag.unavailable || observation == null) {
    return result(MemoBlock.unavailable);
  }
  if (!freshLedger(observation, now, const Duration(seconds: 30))) {
    return result(MemoBlock.stale);
  }
  final memo = merged.memo!;
  final none = memo.type == StellarMemoType.none;
  if (flag == MemoFlag.required &&
      (none || (memo.type == StellarMemoType.text && memo.value.isEmpty))) {
    return result(none ? MemoBlock.required : MemoBlock.emptyText);
  }
  if (none && (!acknowledged || changed)) {
    return result(MemoBlock.acknowledgement);
  }
  return result(null);
}
