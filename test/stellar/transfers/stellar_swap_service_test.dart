import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/account.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/screens/swap/logic/stellar_swap_adapter.dart';
import 'package:fomowl_wallet/services/bridge_service.dart';
import 'package:fomowl_wallet/services/stellar/assets/stellar_asset_verification.dart';
import 'package:fomowl_wallet/services/stellar/assets/stellar_pinned_assets.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_swap_service.dart';

class _FakeStellarSwapService extends StellarSwapService {
  _FakeStellarSwapService(this.quote);
  final StellarSwapQuote? quote;

  @override
  Future<StellarSwapQuote?> quoteSameChainSwap({
    required IssuedAsset? sellAsset,
    required IssuedAsset? buyAsset,
    required String amountStroops,
    required String takerAddress,
    int slippageBps = 100,
  }) async => quote;
}

void main() {
  test('formats and parses Stellar swap/bridge asset IDs', () {
    final usdc = pinnedUsdc(StellarNetwork.pubnet);
    expect(formatStellarAssetId(null), 'XLM');
    expect(formatStellarAssetId(usdc), 'USDC:${usdc.issuer}');
    expect(parseStellarIssuedId('XLM'), isNull);
    expect(parseStellarIssuedId('USDC:${usdc.issuer}'), usdc);
    expect(() => parseStellarIssuedId('invalid'), throwsFormatException);
    expect(formatStroopsDecimal('125500000'), '12.55');
  });

  test('parses StellarSwapQuote from Soroswap and Horizon responses', () {
    final q = StellarSwapQuote.fromJson({
      'protocol_used': 'StellarDex',
      'amount_in': '10000000',
      'amount_out': '3900000',
      'tx_data': {
        'minBuyAmount': '3861000',
        'pathPayment': {'destination_amount': '0.3900000'},
      },
    });
    expect(q.protocol, 'StellarDex');
    expect(q.amountOut, '3900000');
    expect(q.minAmountOut, '3861000');
    expect(q.pathPayment?['destination_amount'], '0.3900000');
  });

  test('BridgeStepTx requires non-empty memo for Stellar transfers', () {
    final valid = BridgeStepTx(
      stepId: 'near_intents_deposit',
      description: 'Deposit to NEAR Intents',
      to: 'GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6',
      data: '0x',
      value: BigInt.zero,
      chainId: BridgeService.stellarBridgeChainId,
      stellarTo: 'GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6',
      stellarMemo: '123456',
      stellarAmount: BigInt.from(10000000),
      stellarAsset: 'XLM',
    );
    final missingMemo = BridgeStepTx(
      stepId: 'near_intents_deposit',
      description: 'Deposit to NEAR Intents',
      to: 'GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6',
      data: '0x',
      value: BigInt.zero,
      chainId: BridgeService.stellarBridgeChainId,
      stellarTo: 'GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6',
      stellarMemo: '',
      stellarAmount: BigInt.from(10000000),
      stellarAsset: 'XLM',
    );
    expect(valid.isStellarTransfer, isTrue);
    expect(missingMemo.isStellarTransfer, isFalse);
  });

  test(
    'buildStellarSwapTokens returns XLM + curated assets with 7 decimals',
    () {
      final ledger = (sequence: 100, closeTime: DateTime.utc(2026, 12, 30));
      final usdc = pinnedUsdc(StellarNetwork.pubnet);
      final account = ActiveStellarAccount(
        StellarNetwork.pubnet,
        'GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6',
        observedLedger: ledger,
        sequence: BigInt.from(1),
        subentryCount: 1,
        numSponsoring: 0,
        numSponsored: 0,
        balances: [
          (
            asset: StellarAsset.native,
            balance: BigInt.from(50000000), // 5 XLM
            buyingLiabilities: BigInt.zero,
            sellingLiabilities: BigInt.zero,
            trustline: null,
          ),
          (
            asset: usdc,
            balance: BigInt.from(12500000), // 1.25 USDC
            buyingLiabilities: BigInt.zero,
            sellingLiabilities: BigInt.zero,
            trustline: (
              limit: BigInt.from(1000000000),
              authorization: TrustlineAuthorization.authorized,
              authRequired: false,
              authRevocable: false,
              clawbackEnabled: false,
            ),
          ),
        ],
        signers: const [],
        thresholds: (masterWeight: 1, low: 0, medium: 0, high: 0),
      );
      final evidence = (
        account: account,
        ledger: (
          network: StellarNetwork.pubnet,
          observedLedger: ledger,
          baseReserveStroops: BigInt.from(5000000),
          baseFeeStroops: BigInt.from(100),
        ),
        assets: StellarAssetVerification(StellarNetwork.pubnet, [
          usdc,
        ], report: (_) {}),
        stats: null,
      );

      final tokens = buildStellarSwapTokens(StellarNetwork.pubnet, evidence);
      expect(tokens.map((t) => t.symbol).toList(), [
        'XLM',
        'USDC',
        'EURC',
        'PYUSD',
      ]);
      expect(tokens.every((t) => t.decimals == 7), isTrue);
      expect(tokens[0].contractAddress, isNull);
      expect(tokens[0].balance, 5.0);
      expect(tokens[1].contractAddress, 'USDC:${usdc.issuer}');
      expect(tokens[1].balance, 1.25);
    },
  );

  test(
    'fetchStellarSwapQuote adapts StellarSwapQuote into NonEvmQuoteResult',
    () async {
      final tokens = buildStellarSwapTokens(StellarNetwork.pubnet, null);
      final fake = _FakeStellarSwapService(
        const StellarSwapQuote(
          protocol: 'Soroswap',
          amountIn: '100000000', // 10 XLM
          amountOut: '39000000', // 3.9 USDC
          minAmountOut: '38610000',
        ),
      );
      final result = await fetchStellarSwapQuote(
        service: fake,
        fromToken: tokens[0],
        toToken: tokens[1],
        amountText: '10',
        walletAddress:
            'GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6',
        slippageBps: 100,
        timeout: const Duration(seconds: 5),
      );
      expect(result.isSuccess, isTrue);
      expect(result.amountOutFormatted, '3.9');
      expect(result.unitRate, closeTo(0.39, 0.0001));
      expect(result.swapQuote?.amountOutWei, '39000000');
      expect(result.swapQuote?.minAmountOutWei, '38610000');
    },
  );
}
