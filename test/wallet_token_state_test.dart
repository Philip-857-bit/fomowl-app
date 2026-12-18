import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/token.dart';
import 'package:fomowl_wallet/models/token_standard.dart';
import 'package:fomowl_wallet/services/blockchain_service.dart';

void main() {
  test(
    'getWalletTokenState returns empty default state when no cache exists',
    () {
      final service = BlockchainService();

      final state = service.getWalletTokenState(
        '0x0000000000000000000000000000000000000001',
      );

      expect(state.tokens, isEmpty);
      expect(state.source, 'none');
      expect(state.isLoading, isFalse);
      expect(state.isStale, isFalse);
      expect(state.message, isNull);
    },
  );

  test('WalletTokenState copyWith preserves unspecified fields', () {
    const original = WalletTokenState(
      tokens: [
        Token(
          symbol: 'OWL',
          name: 'FOMOwl',
          balance: 1,
          valueUsd: 1,
          changePercent24h: 0,
        ),
      ],
      source: 'cache',
      isLoading: false,
      isStale: true,
      message: 'cached',
    );

    final updated = original.copyWith(isLoading: true, source: 'live');

    expect(updated.tokens, original.tokens);
    expect(updated.source, 'live');
    expect(updated.isLoading, isTrue);
    expect(updated.isStale, isTrue);
    expect(updated.message, 'cached');
  });

  test('live price refresh accepts a recovered sub-micro token price', () {
    final shouldApply = BlockchainService.shouldApplyLivePriceUpdate(
      currentPrice: 0,
      nextPrice: 0.000000000689739,
      currentChange: 0,
      nextChange: 0,
    );

    expect(shouldApply, isTrue);
  });

  test('ensureNativeTokenPresent prepends native token when missing', () {
    const usdc = Token(
      symbol: 'USDC',
      name: 'USD Coin',
      contractAddress: '0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913',
      balance: 167.5,
      valueUsd: 167.43,
      changePercent24h: 0.01,
      decimals: 6,
      networkKey: 'evm:8453',
      tokenStandard: TokenStandard.erc20,
    );
    const nativeEth = Token(
      symbol: 'ETH',
      name: 'Base',
      balance: 0,
      valueUsd: 0,
      changePercent24h: 0,
      decimals: 18,
      isCertified: true,
      networkKey: 'evm:8453',
      tokenStandard: TokenStandard.native,
    );

    final ensured = BlockchainService.ensureNativeTokenPresent([
      usdc,
    ], nativeToken: nativeEth);
    expect(ensured.length, 2);
    expect(ensured.first.symbol, 'ETH');
    expect(ensured.first.contractAddress, isNull);
    expect(ensured.first.tokenStandard, TokenStandard.native);

    final deduped = BlockchainService.ensureNativeTokenPresent(
      ensured,
      nativeToken: nativeEth,
    );
    expect(deduped.length, 2);
  });

  test('BlockchainService.tokens includes activeNativeToken by default', () {
    final service = BlockchainService();
    final tokens = service.tokens;
    expect(tokens, isNotEmpty);
    expect(
      tokens.any(
        (token) =>
            (token.contractAddress == null ||
                token.contractAddress!.trim().isEmpty) ||
            token.effectiveTokenStandard == TokenStandard.native,
      ),
      isTrue,
    );
  });
}
