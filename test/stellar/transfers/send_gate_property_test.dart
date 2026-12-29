import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/account.dart';
import 'package:fomowl_wallet/models/stellar/transaction.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/services/stellar/assets/stellar_asset_verification.dart';
import 'package:fomowl_wallet/services/stellar/assets/stellar_pinned_assets.dart';
import 'package:fomowl_wallet/services/stellar/assets/stellar_trustline_policy.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_send_gate.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_operation_selector.dart';
import '../account/reserve_samples.dart';

final usdc = pinnedUsdc(network);
final assets = StellarAssetVerification(network, [usdc], report: (_) {});
ActiveStellarAccount wallet(
  String id,
  int total, {
  int age = 0,
  bool extra = false,
  int high = 1,
  bool line = false,
  int balance = 100,
  int buying = 0,
  int selling = 0,
  bool authorized = true,
}) {
  final base = active(total, age: age);
  return ActiveStellarAccount(
    network,
    id,
    observedLedger: base.observedLedger,
    sequence: BigInt.one,
    subentryCount: line ? 1 : 0,
    numSponsoring: 0,
    numSponsored: 0,
    balances: [
      ...base.balances,
      if (line)
        (
          asset: usdc,
          balance: BigInt.from(balance),
          buyingLiabilities: BigInt.from(buying),
          sellingLiabilities: BigInt.from(selling),
          trustline: (
            limit: BigInt.from(200),
            authorization: authorized
                ? TrustlineAuthorization.authorized
                : TrustlineAuthorization.maintainLiabilities,
            authRequired: true,
            authRevocable: false,
            clawbackEnabled: false,
          ),
        ),
    ],
    signers: [
      (key: id, weight: 1, type: 'ed25519'),
      if (extra) (key: 'other', weight: 1, type: 'ed25519'),
    ],
    thresholds: (masterWeight: 1, low: 1, medium: 1, high: high),
  );
}

SendDecision runGate(
  ActiveStellarAccount source,
  StellarAccountState? recipient, {
  StellarOperation operation = StellarOperation.payment,
  StellarAsset asset = StellarAsset.native,
  BigInt? amount,
  int fee = 100,
  int reserve = 5,
}) => checkSend(
  assets: assets,
  source: source,
  recipient: recipient,
  intent: (
    operation: operation,
    asset: asset,
    amountOrLimit: amount ?? BigInt.from(50),
    destination: recipient == null
        ? null
        : StellarDestination.account(recipient.accountId),
    memo: MemoInput(StellarMemoType.none, '', MemoOrigin.manual),
  ),
  ledger: params(reserve),
  maximumFee: BigInt.from(fee),
  now: now,
);

void main() {
  // Property 16
  test(
    '256 combinations require sufficient fee and amount, fresh evidence and master-only signing',
    () {
      for (var i = 0; i < 256; i++) {
        bool bit(int n) => i & (1 << n) != 0;
        final issued = bit(0);
        final source = wallet(
          'source',
          (issued ? 115 : 160) - (bit(1) ? 1 : 0),
          line: issued,
          age: bit(2) ? 31 : 30,
          extra: bit(3),
          high: bit(4) ? 2 : 1,
          authorized: !bit(5),
          selling: bit(6) ? 51 : 50,
        );
        final recipient = wallet(
          'recipient',
          0,
          line: issued,
          buying: bit(7) ? 51 : 50,
        );
        final result = runGate(
          source,
          recipient,
          asset: issued ? usdc : StellarAsset.native,
        );
        final allowed =
            !(bit(1) || bit(2) || bit(3) || bit(4)) &&
            (!issued || !(bit(5) || bit(6) || bit(7)));
        expect(result.allowed, allowed, reason: 'mask $i');
      }
    },
  );
  test('activation minimum and maximum fee are both binding', () {
    final absent = AccountAbsent(network, 'recipient', observed());
    SendDecision create(int balance, int amount) => runGate(
      wallet('sender', balance),
      absent,
      operation: StellarOperation.createAccount,
      amount: BigInt.from(amount),
    );
    expect(create(120, 10).allowed, isTrue);
    expect(create(119, 10).shortfall, BigInt.one);
    expect(create(120, 9).minimum, BigInt.from(10));
    expect(
      runGate(wallet('sender', 120), absent).block,
      SendBlock.wrongOperation,
    );
    expect(
      runGate(wallet('sender', 120), absent, asset: usdc).operationBlock,
      OperationBlock.needsActivation,
    );
  });
  test(
    'issued sends need both trustlines, exact capacity, spendable units and XLM fee',
    () {
      final a = wallet('sender', 115, line: true);
      SendDecision pay(ActiveStellarAccount to) => runGate(a, to, asset: usdc);
      expect(pay(wallet('dest', 0)).lineBlock, TrustlineBlock.absent);
      expect(
        pay(wallet('dest', 0, line: true, authorized: false)).lineBlock,
        TrustlineBlock.unauthorized,
      );
      expect(
        pay(wallet('dest', 0, line: true, buying: 51)).lineBlock,
        TrustlineBlock.full,
      );
      expect(
        pay(wallet('dest', 0, line: true, age: 31)).operationBlock,
        OperationBlock.refreshDestination,
      );
      expect(
        pay(wallet(usdc.issuer, 0, line: true)).operationBlock,
        OperationBlock.issuerPayment,
      );
      expect(pay(a).operationBlock, OperationBlock.selfPayment);
      expect(
        runGate(
          wallet('sender', 114, line: true),
          wallet('dest', 0, line: true),
          asset: usdc,
        ).shortfall,
        BigInt.one,
      );
    },
  );
  final data = jsonDecode(
    File(
      'test/fixtures/stellar/acceptance/reserves/balances.json',
    ).readAsStringSync(),
  );
  for (final row in data['cases']) {
    final e = row['expected'];
    final decision = e['addTrustlineDecision'] ?? e['removeTrustlineDecision'];
    if (decision == null) continue;
    test(row['id'], () {
      final line = e['trustline'];
      final source = wallet(
        'sender',
        int.parse(row['account']['balanceStroops']),
        line: line != null,
        balance: int.parse(line?['balanceStroops'] ?? '0'),
        buying: int.parse(line?['buyingLiabilitiesStroops'] ?? '0'),
        selling: int.parse(line?['sellingLiabilitiesStroops'] ?? '0'),
      );
      final result = runGate(
        source,
        null,
        asset: usdc,
        operation: StellarOperation.changeTrust,
        amount: line == null ? StellarNumbers.maxI64 : BigInt.zero,
        fee: int.parse(data['feePerOperationStroops']),
        reserve: int.parse(row['baseReserveStroops']),
      );
      expect(result.allowed, decision == 'allow');
      expect(result.lineBlock, switch (e['reason']) {
        'reserve_and_fee_exceed_spendable' => TrustlineBlock.insufficientXlm,
        'trustline_balance_not_zero' => TrustlineBlock.balance,
        'trustline_liabilities_not_zero' => TrustlineBlock.liabilities,
        null => null,
        _ => fail('unknown reason'),
      });
    });
  }
}
