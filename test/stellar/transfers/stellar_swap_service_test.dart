import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/services/bridge_service.dart';
import 'package:fomowl_wallet/services/stellar/assets/stellar_pinned_assets.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_swap_service.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';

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
}
