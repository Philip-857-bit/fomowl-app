import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:fomowl_wallet/l10n/app_localizations.dart';
import 'package:fomowl_wallet/models/chain.dart';
import 'package:fomowl_wallet/models/token.dart';
import 'package:fomowl_wallet/screens/swap/widgets/bridge_tab_content.dart';
import 'package:fomowl_wallet/services/blockchain_service.dart';
import 'package:fomowl_wallet/services/bridge_service.dart';
import 'package:fomowl_wallet/models/bitcoin_account_state.dart';
import 'package:fomowl_wallet/models/bitcoin_discovery.dart';
import 'package:fomowl_wallet/models/bitcoin_network_data.dart';
import 'package:fomowl_wallet/models/bitcoin_wallet_balance.dart';
import 'bitcoin_wallet_balance_test.dart' as balance_fixtures;

Token token(String symbol, String networkKey, {String? address}) => Token(
  symbol: symbol,
  name: symbol,
  contractAddress: address,
  balance: 1,
  valueUsd: 1,
  priceUsd: 1,
  changePercent24h: 0,
  networkKey: networkKey,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  BitcoinWalletSnapshot funds(int segwit, int taproot) {
    final base = balance_fixtures.fixture(pending84: 0);
    return BitcoinWalletSnapshot(
      BitcoinDiscoverySnapshot(
        state: base.state,
        ownership: base.ownership,
        scannedAt: base.scannedAt,
        activity: {
          for (final entry in base.ownership.entries)
            entry.key: BitcoinAddressActivity.fromJson({
              'address': entry.key,
              'used': true,
              'txCount': 1,
              'confirmedBalanceSats':
                  entry.value.account.purpose == BitcoinPurpose.bip84
                  ? segwit
                  : taproot,
              'mempoolBalanceSats': 0,
              'utxos': [
                if ((entry.value.account.purpose == BitcoinPurpose.bip84
                        ? segwit
                        : taproot) >
                    0)
                  {
                    'txid': 'a' * 64,
                    'vout': 0,
                    'valueSats':
                        entry.value.account.purpose == BitcoinPurpose.bip84
                        ? segwit
                        : taproot,
                    'address': entry.key,
                    'scriptPubkeyHex': '0014${'00' * 20}',
                    'confirmed': true,
                    'blockHeight': 1,
                  },
              ],
            }),
        },
      ),
    );
  }

  test('Bitcoin bridge rejects unavailable and zero spendable balances', () {
    expect(bitcoinBridgeHasFunds(null, BigInt.one), isFalse);
    expect(bitcoinBridgeHasFunds(funds(0, 0), BigInt.one), isFalse);
    expect(bitcoinBridgeHasFunds(funds(1000, 0), BigInt.zero), isFalse);
    expect(bitcoinBridgeHasFunds(funds(1000, 0), -BigInt.one), isFalse);
  });
  test('Bitcoin bridge requires one funded purpose plus fee headroom', () {
    expect(bitcoinBridgeHasFunds(funds(100, 100), BigInt.from(150)), isFalse);
    expect(bitcoinBridgeHasFunds(funds(150, 0), BigInt.from(150)), isFalse);
    expect(bitcoinBridgeHasFunds(funds(200, 0), BigInt.from(150)), isTrue);
    expect(bitcoinBridgeHasFunds(funds(0, 200), BigInt.from(150)), isTrue);
  });

  test('bridge origin tokens are scoped to the active chain', () {
    final tokens = [
      token('ETH', 'evm:1'),
      token('USDC', 'evm:8453', address: '0xbase'),
      token('SOL', 'solana:mainnet-beta'),
      token('USDT', 'tron:mainnet', address: 'TR7NH'),
    ];

    final tronTokens = filterBridgeOriginTokens(
      tokens: tokens,
      activeNetworkKey: 'tron:mainnet',
      activeFamily: ChainFamily.tron,
      nativeSymbol: 'TRX',
    );
    final baseTokens = filterBridgeOriginTokens(
      tokens: tokens,
      activeNetworkKey: 'evm:8453',
      activeFamily: ChainFamily.evm,
      nativeSymbol: 'ETH',
    );

    expect(tronTokens.map((item) => item.symbol), ['USDT']);
    expect(baseTokens.map((item) => item.symbol), ['USDC']);

    final acTokens = filterBridgeOriginTokens(
      tokens: [
        token('RWA', 'evm:42420'),
        token(
          'WRWA',
          'evm:42420',
          address: '0x2584d40b5553e81bb9dec0b6cd1a2e504aab1709',
        ),
        token(
          'USDC',
          'evm:42420',
          address: '0x2b7c1342cc64add10b2a79c8f9767d2667de64b2',
        ),
      ],
      activeNetworkKey: 'evm:42420',
      activeFamily: ChainFamily.evm,
      nativeSymbol: 'RWA',
    );
    expect(acTokens.map((item) => item.symbol), ['USDC']);
  });

  test('bridge fee and origin network fee placeholders are accurate', () {
    expect(formatBridgeFeeUsd(null), r'$0.00');
    expect(formatBridgeFeeUsd(0), r'$0.00');
    expect(formatBridgeFeeUsd(0.25), r'$0.25');
    expect(hasQuotedOriginNetworkFee(null), isFalse);
    expect(hasQuotedOriginNetworkFee(0), isFalse);
    expect(hasQuotedOriginNetworkFee(0.01), isTrue);
  });

  test('platform fee uses USD through 100 dollars and percent above it', () {
    expect(
      formatBridgePlatformFee(swapAmountUsd: 100, feeUsd: 1, feeBps: 100),
      r'$1.00',
    );
    expect(
      formatBridgePlatformFee(
        swapAmountUsd: 100.01,
        feeUsd: 1.0001,
        feeBps: 100,
      ),
      '1.00%',
    );
  });

  test(
    'destination USD uses quote or destination metadata, not origin tokens',
    () {
      expect(
        destinationAmountUsd(
          quoteAmountUsd: 19.75,
          amountText: '20',
          destinationSymbol: 'WBTC',
        ),
        19.75,
      );
      expect(
        destinationAmountUsd(
          quoteAmountUsd: 0,
          amountText: '0.001',
          destinationSymbol: 'WBTC',
          destinationPriceUsd: 65000,
        ),
        65,
      );
      expect(
        destinationAmountUsd(
          quoteAmountUsd: 0,
          amountText: '12.5',
          destinationSymbol: 'USDT',
        ),
        12.5,
      );
      expect(
        destinationAmountUsd(
          quoteAmountUsd: 0,
          amountText: '2',
          destinationSymbol: 'SOL',
        ),
        isNull,
      );
    },
  );

  test('Solana and TRON bridge chain controls have catalog logos', () {
    expect(bridgeFamilyLogoUrl(ChainFamily.solana), isNotEmpty);
    expect(bridgeFamilyLogoUrl(ChainFamily.tron), isNotEmpty);
  });

  test(
    'Relay Base to BNB and BNB to Solana quotes execute without a deadline',
    () {
      final now = DateTime.utc(2026, 12, 6, 12);
      final steps = [
        BridgeStepTx(
          stepId: 'deposit',
          description: 'Deposit',
          to: '0x1111111111111111111111111111111111111111',
          data: '0x',
          value: BigInt.zero,
          chainId: 8453,
        ),
      ];
      for (final route in [
        (8453, 56),
        (56, BridgeService.relaySolanaChainId),
      ]) {
        final quote = _bridgeQuote(
          originChainId: route.$1,
          destinationChainId: route.$2,
          routeProvider: 'Relay',
          receivedAt: now.subtract(const Duration(seconds: 1)),
          steps: steps,
        );
        expect(committedBridgeQuoteIsFresh(quote, now: now), isTrue);
      }
    },
  );

  test(
    'deadline-less Relay quotes expire and incomplete quotes fail closed',
    () {
      final now = DateTime.utc(2026, 12, 6, 12);
      final steps = [
        BridgeStepTx(
          stepId: 'deposit',
          description: 'Deposit',
          to: '0x1111111111111111111111111111111111111111',
          data: '0x',
          value: BigInt.zero,
          chainId: 8453,
        ),
      ];
      BridgeQuote quote({
        DateTime? receivedAt,
        String routeProvider = 'relay',
        bool committed = true,
        List<BridgeStepTx>? executionSteps,
      }) => _bridgeQuote(
        originChainId: 8453,
        destinationChainId: 56,
        routeProvider: routeProvider,
        receivedAt: receivedAt,
        committed: committed,
        steps: executionSteps ?? steps,
      );

      expect(
        committedBridgeQuoteIsFresh(
          quote(receivedAt: now.subtract(const Duration(seconds: 119))),
          now: now,
        ),
        isTrue,
      );
      expect(
        committedBridgeQuoteIsFresh(
          quote(receivedAt: now.subtract(const Duration(minutes: 2))),
          now: now,
        ),
        isFalse,
      );
      expect(
        committedBridgeQuoteIsFresh(
          quote(receivedAt: now.add(const Duration(seconds: 1))),
          now: now,
        ),
        isFalse,
      );
      expect(committedBridgeQuoteIsFresh(quote(), now: now), isFalse);
      expect(
        committedBridgeQuoteIsFresh(
          quote(receivedAt: now, routeProvider: 'near_intents'),
          now: now,
        ),
        isFalse,
      );
      expect(
        committedBridgeQuoteIsFresh(
          quote(receivedAt: now, committed: false),
          now: now,
        ),
        isFalse,
      );
      expect(
        committedBridgeQuoteIsFresh(
          quote(receivedAt: now, executionSteps: const []),
          now: now,
        ),
        isFalse,
      );
    },
  );

  test(
    'bridge approval fingerprint ignores balance refresh but not token changes',
    () {
      final first = token('USDT', 'evm:56', address: '0xABC');
      final refreshed = token('USDT', 'evm:56', address: '0xabc');
      expect(identical(first, refreshed), isFalse);
      expect(bridgeTokenApprovalKey(first), bridgeTokenApprovalKey(refreshed));
      expect(
        bridgeTokenApprovalKey(token('USDT', 'evm:56', address: '0xdef')),
        isNot(bridgeTokenApprovalKey(first)),
      );
      expect(
        bridgeTokenApprovalKey(token('USDC', 'evm:56', address: '0xabc')),
        isNot(bridgeTokenApprovalKey(first)),
      );
    },
  );

  test('same-chain committed quotes do not require a bridge deadline', () {
    final now = DateTime.utc(2026, 9, 12, 12);
    final sameChainQuote = _bridgeQuote(
      originChainId: 56,
      destinationChainId: 56,
    );
    final expiredSameChainQuote = _bridgeQuote(
      originChainId: 56,
      destinationChainId: 56,
      deadline: now.subtract(const Duration(seconds: 1)),
    );
    final crossChainQuote = _bridgeQuote(
      originChainId: 56,
      destinationChainId: 1,
    );

    expect(committedBridgeQuoteIsFresh(sameChainQuote, now: now), isTrue);
    expect(committedBridgeQuoteIsFresh(crossChainQuote, now: now), isFalse);
    expect(
      committedBridgeQuoteIsFresh(expiredSameChainQuote, now: now),
      isFalse,
    );
  });

  testWidgets('bridge token modal stays on the active chain', (tester) async {
    final blockchain = _BridgeBlockchainService();
    final tokens = [
      token('ETH', 'evm:1'),
      token('SOL', 'solana:mainnet-beta'),
      Token(
        symbol: 'USDT',
        name: 'TRON Tether',
        contractAddress: 'TR7NH',
        balance: 12,
        valueUsd: 12,
        priceUsd: 1,
        changePercent24h: 0,
        decimals: 6,
        networkKey: 'tron:mainnet',
      ),
    ];

    await tester.pumpWidget(
      ChangeNotifierProvider<BlockchainService>.value(
        value: blockchain,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: _BridgeSelectorHarness(
              tokens: tokens,
              blockchain: blockchain,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Choose token'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('bridge-family-evm')), findsNothing);
    expect(find.byKey(const ValueKey('bridge-family-solana')), findsNothing);
    expect(find.byKey(const ValueKey('bridge-family-tron')), findsNothing);
    expect(find.text('TRON Tether'), findsOneWidget);
    expect(find.text('ETH'), findsNothing);
    expect(find.text('SOL'), findsNothing);

    await tester.tap(find.text('TRON Tether'));
    await tester.pumpAndSettle();

    expect(find.text('selected:USDT'), findsOneWidget);
    expect(blockchain.activeNetworkKey, 'tron:mainnet');
  });

  test(
    'bridgeStatusPollAttempts bounds foreground wait for Bitcoin routes',
    () {
      expect(
        bridgeStatusPollAttempts(
          _bridgeQuote(
            originChainId: 56,
            destinationChainId: BridgeService.relayBitcoinChainId,
          ),
        ),
        3,
      );
      expect(
        bridgeStatusPollAttempts(
          _bridgeQuote(originChainId: 56, destinationChainId: 8453),
        ),
        15,
      );
    },
  );
}

BridgeQuote _bridgeQuote({
  required int originChainId,
  required int destinationChainId,
  DateTime? deadline,
  DateTime? receivedAt,
  String routeProvider = '0x',
  bool committed = true,
  List<BridgeStepTx> steps = const [],
}) => BridgeQuote(
  originChainId: originChainId,
  destinationChainId: destinationChainId,
  amountIn: '1',
  amountOut: '1',
  amountOutUsd: 1,
  bridgeFeeUsd: 0,
  gasFeeUsd: 0,
  routeProvider: routeProvider,
  platformFeeBps: 0,
  platformFeeUsd: 0,
  effectiveSlippageBps: 50,
  timeEstimateSeconds: null,
  requestId: '',
  steps: steps,
  committed: committed,
  deadline: deadline,
  receivedAt: receivedAt,
);

class _BridgeSelectorHarness extends StatefulWidget {
  const _BridgeSelectorHarness({
    required this.tokens,
    required this.blockchain,
  });

  final List<Token> tokens;
  final BlockchainService blockchain;

  @override
  State<_BridgeSelectorHarness> createState() => _BridgeSelectorHarnessState();
}

class _BridgeSelectorHarnessState extends State<_BridgeSelectorHarness> {
  Token? selected;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        TextButton(
          onPressed: () async {
            final value = await showDialog<Object?>(
              context: context,
              builder: (_) => buildBridgeOriginTokenDialog(
                tokens: widget.tokens,
                chainId: widget.blockchain.activeTokenStorageChainId,
                activeNetworkKey: widget.blockchain.activeNetworkKey,
                activeFamily: widget.blockchain.activeFamily,
                nativeSymbol: widget.blockchain.activeNetworkSymbol,
              ),
            );
            if (mounted && value is Token) setState(() => selected = value);
          },
          child: const Text('Choose token'),
        ),
        if (selected != null) Text('selected:${selected!.symbol}'),
      ],
    );
  }
}

class _BridgeBlockchainService extends BlockchainService {
  @override
  String get activeNetworkKey => 'tron:mainnet';

  @override
  ChainFamily get activeFamily => ChainFamily.tron;

  @override
  String get activeNetworkSymbol => 'TRX';

  @override
  int get activeTokenStorageChainId => -195;
}
