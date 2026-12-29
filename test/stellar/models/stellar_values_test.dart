import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/account.dart';
import 'package:fomowl_wallet/models/stellar/journal.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/stellar/transaction.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';

void main() {
  test(
    'all u64 IDs and signed stroop precision survive model construction',
    () {
      const max = '18446744073709551615';
      expect(StellarDestination.muxed('M', 'G', max).muxedId, max);
      expect(MemoInput(StellarMemoType.id, max, MemoOrigin.qr).value, max);
      expect(
        MemoInput(StellarMemoType.id, '00042', MemoOrigin.manual).value,
        '42',
      );
      expect(
        MemoInput(StellarMemoType.text, ' 00042 ', MemoOrigin.manual).value,
        ' 00042 ',
      );
      expect(
        StellarNumbers.stroops('9223372036854775807'),
        StellarNumbers.maxI64,
      );
      expect(
        () => StellarNumbers.stroops('9223372036854775808'),
        throwsFormatException,
      );
      for (final bad in [
        '',
        '-1',
        '+2',
        '1.5',
        '1e2',
        ' 1',
        '18446744073709551616',
      ]) {
        expect(() => StellarNumbers.id(bad), throwsFormatException);
      }
    },
  );

  test('issued assets preserve case and issuer identity', () {
    expect(IssuedAsset('USDC', 'A'), IssuedAsset('USDC', 'A'));
    expect(IssuedAsset('USDC', 'A'), isNot(IssuedAsset('USDC', 'B')));
    expect(IssuedAsset('USDC', 'A'), isNot(IssuedAsset('usdc', 'A')));
  });

  test('unknown account state never becomes a zero balance', () {
    const network = StellarNetwork.pubnet;
    const StellarAccountState unavailable = AccountUnavailable(network, 'G');
    expect(unavailable, isNot(isA<ActiveStellarAccount>()));
    final ledger = (sequence: 42, closeTime: DateTime.utc(2026));
    ActiveStellarAccount account(List<StellarBalance> balances) =>
        ActiveStellarAccount(
          network,
          'G',
          observedLedger: ledger,
          sequence: BigInt.one,
          subentryCount: 0,
          numSponsoring: 0,
          numSponsored: 0,
          balances: balances,
          signers: const [],
          thresholds: (masterWeight: 1, low: 0, medium: 0, high: 0),
        );
    expect(() => account([]), throwsFormatException);
    final balances = <StellarBalance>[
      (
        asset: StellarAsset.native,
        balance: BigInt.zero,
        buyingLiabilities: BigInt.zero,
        sellingLiabilities: BigInt.zero,
        trustline: null,
      ),
    ];
    final active = account(balances);
    balances.clear();
    expect(active.balances.single.balance, BigInt.zero);
    expect(() => active.balances.clear(), throwsUnsupportedError);
  });

  test('journal scopes identical hashes by network and snapshots attempts', () {
    final now = DateTime.utc(2026);
    final StellarSummary payment = (
      operation: StellarOperation.payment,
      destination: const StellarDestination.account('G2'),
      asset: StellarAsset.native,
      amountOrLimit: BigInt.one,
      memo: MemoInput(StellarMemoType.none, '', MemoOrigin.manual),
    );
    JournalIdentity identity(StellarNetwork network) => (
      intentId: 'intent',
      network: network,
      source: 'G',
      sequence: BigInt.one,
      transactionHash: 'hash',
      summary: payment,
    );
    final attempts = <RelayAttempt>[(number: 1, startedAt: now, outcome: null)];
    final active = JournalEntry(
      identity: identity(StellarNetwork.testnet),
      envelopeXdr: 'fixture',
      maxTime: BigInt.from(120),
      state: JournalState.pending,
      attempts: attempts,
      createdAt: now,
      updatedAt: now,
    );
    attempts.clear();
    expect(active.attempts.single.outcome, isNull);
    expect(active.identity, isNot(identity(StellarNetwork.pubnet)));
  });
}
