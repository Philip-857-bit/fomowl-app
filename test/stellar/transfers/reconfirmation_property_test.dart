import 'package:fomowl_wallet/services/stellar/network/codecs/contract_codec.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/account.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/stellar/transaction.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_intent_service.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_memo_policy.dart';
import '../account/reserve_samples.dart';
import 'send_gate_property_test.dart' show assets, wallet;

StellarReview sample(int mask) {
  bool changed(int bit) => mask & (1 << bit) != 0;
  return (
    intent: (
      intentId: 'stable',
      network: changed(0) ? StellarNetwork.pubnet : network,
      source: changed(1) ? 'other' : 'sender',
      sequence: BigInt.from(changed(2) ? 12 : 11),
      feePerOperation: BigInt.from(changed(3) ? 3 : 2),
      confirmedMaxFee: BigInt.from(changed(4) ? 4 : 3),
      maxTime: BigInt.from(changed(5) ? 301 : 300),
      summary: (
        operation: changed(6)
            ? StellarOperation.createAccount
            : StellarOperation.payment,
        destination: StellarDestination.muxed(
          changed(7) ? 'M2' : 'M1',
          'G',
          changed(8) ? '2' : '1',
        ),
        asset: IssuedAsset('USDC', changed(9) ? 'other' : 'issuer'),
        amountOrLimit: BigInt.from(changed(10) ? 2 : 1),
        memo: MemoInput(
          changed(11) ? StellarMemoType.id : StellarMemoType.text,
          changed(12) ? '9' : '8',
          MemoOrigin.manual,
        ),
      ),
    ),
    flag: changed(13) ? MemoFlag.required : MemoFlag.notSet,
    highFee: false,
    warnDelay: false,
    duplicate: false,
  );
}

void main() {
  test('intent IDs are distinct and satisfy the frozen submit schema', () {
    final seen = <String>{};
    for (var i = 0; i < 256; i++) {
      final id = StellarIntentService.newId();
      expect(seen.add(id), isTrue);
      validateRequest('postSubmit', {
        'intentId': id,
        'walletAddress': '0x${'a' * 40}',
        'expectedTransactionHash': 'b' * 64,
        'envelopeXdr': 'AQ==',
      });
    }
  });
  test(
    'Property 17: every combination of changed fields invalidates confirmation',
    () {
      final original = sample(0);
      for (var mask = 0; mask < 1 << 14; mask++) {
        expect(
          needsReconfirmation(original, sample(mask)),
          mask != 0,
          reason: 'mask $mask',
        );
      }
    },
  );
  test(
    'refresh changes activation to payment, rechecks memo flag and fee funding',
    () {
      final builder = StellarIntentService();
      final id = StellarIntentService.newId();
      StellarReview review(
        StellarAccountState recipient,
        MemoFlag flag, {
        int funds = 1000,
        int age = 0,
      }) => builder.review(
        intentId: id,
        request: (
          operation: StellarOperation.payment,
          destination: const StellarDestination.account('recipient'),
          asset: StellarAsset.native,
          amountOrLimit: BigInt.from(100),
          memo: MemoInput(StellarMemoType.text, 'route', MemoOrigin.manual),
        ),
        evidence: (
          source: wallet('sender', funds),
          recipient: recipient,
          ledger: params(10),
          fees: null,
          assets: assets,
          flag: flag,
          memoObservation: observed(age),
        ),
        now: now,
        acknowledgedNoMemo: false,
        duplicate: false,
      );
      final first = review(
        AccountAbsent(network, 'recipient', observed()),
        MemoFlag.unavailable,
      );
      final found = wallet('recipient', 1000);
      final next = review(found, MemoFlag.required);
      expect(first.intent.summary.operation, StellarOperation.createAccount);
      expect(next.intent.summary.operation, StellarOperation.payment);
      expect(needsReconfirmation(first, next), isTrue);
      expect(needsReconfirmation(next, review(found, MemoFlag.notSet)), isTrue);
      expect(() => review(found, MemoFlag.required, age: 31), throwsStateError);
      expect(
        () => review(found, MemoFlag.required, funds: 120),
        throwsStateError,
      );
    },
  );
}
