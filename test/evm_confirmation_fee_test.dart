import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:fomowl_wallet/l10n/app_localizations.dart';
import 'package:fomowl_wallet/models/evm_fee_quote.dart';
import 'package:fomowl_wallet/models/chain.dart';
import 'package:fomowl_wallet/models/token.dart';
import 'package:fomowl_wallet/services/blockchain_service.dart';
import 'package:fomowl_wallet/services/currency_controller.dart';
import 'package:fomowl_wallet/services/wallet_service.dart';
import 'package:fomowl_wallet/screens/wallet/transfer_confirmation_screen.dart';
import 'package:fomowl_wallet/screens/wallet/widgets/transfer_confirmation/confirm_button.dart';
import 'package:fomowl_wallet/screens/wallet/widgets/transfer_confirmation/transaction_details_card.dart';
import 'package:fomowl_wallet/screens/wallet/widgets/transfer_confirmation/amount_summary.dart';
import 'helpers/test_fonts.dart';
import 'evm_fee_options_test.dart' as fixtures;

class Chain extends BlockchainService {
  @override
  String get activeNetworkKey => 'evm:1';
  @override
  Future<Map<String, double>> getTokenPrices(List<String> ids) async => {};
}

class Wallet extends WalletService {
  final response = Completer<EvmFeeQuotes>();
  EvmFeeQuotes? refreshed;
  int calls = 0;
  @override
  Future<String?> getWalletAddressForFamily(ChainFamily family) async =>
      '0x1111111111111111111111111111111111111111';
  @override
  Future<EvmFeeQuotes> quoteTransferFees({
    required int chainId,
    required String fromAddress,
    required String toAddress,
    required BigInt amountInBaseUnits,
    required String rpcUrl,
    String? tokenAddress,
  }) {
    calls++;
    return calls > 1 && refreshed != null
        ? Future.value(refreshed!)
        : response.future;
  }
}

Future<void> mount(WidgetTester tester, Wallet wallet, {Token? token}) async {
  tester.view.physicalSize = const Size(480, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<BlockchainService>(create: (_) => Chain()),
        ChangeNotifierProvider<CurrencyController>(
          create: (_) => CurrencyController(),
        ),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          settings: RouteSettings(
            arguments: {
              'networkKey': 'evm:1',
              'toAddress': '0x2222222222222222222222222222222222222222',
              'amountBaseUnits': token == null
                  ? BigInt.one
                  : BigInt.from(1000000),
              'amount': token == null ? '0.000000000000000001' : '999',
              'token': ?token,
            },
          ),
          builder: (_) => TransferConfirmationScreen(walletService: wallet),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  setUp(installTestFonts);
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  testWidgets(
    'long token amounts fit and exact network fees are not truncated',
    (tester) async {
      final wallet = Wallet();
      await mount(tester, wallet);
      tester.view.physicalSize = const Size(360, 900);
      wallet.response.complete(fixtures.quotes());
      await tester.pumpAndSettle();
      final summary = tester.widget<AmountSummary>(find.byType(AmountSummary));
      expect(summary.fitAmount, isTrue);
      expect(summary.amountText, '0.000000000000000001');
      final card = tester.widget<TransactionDetailsCard>(
        find.byType(TransactionDetailsCard),
      );
      final fee = tester.widget<Text>(find.text(card.gasValue));
      expect(fee.maxLines, 1);
      expect(
        find.ancestor(
          of: find.text(card.gasValue),
          matching: find.byType(FittedBox),
        ),
        findsOneWidget,
      );
      expect(fee.overflow, isNot(TextOverflow.ellipsis));
      expect(fee.style!.fontSize, 12);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'ERC20 maximum total retains separate token and native fee units',
    (tester) async {
      final wallet = Wallet();
      await mount(
        tester,
        wallet,
        token: const Token(
          symbol: 'USDC',
          name: 'USD Coin',
          balance: 1,
          valueUsd: 0,
          changePercent24h: 0,
          decimals: 6,
          contractAddress: '0x3333333333333333333333333333333333333333',
          networkKey: 'evm:1',
        ),
      );
      wallet.response.complete(fixtures.quotes());
      await tester.pumpAndSettle();
      final card = tester.widget<TransactionDetailsCard>(
        find.byType(TransactionDetailsCard),
      );
      expect(card.maxTotalDisplay, '1 USDC + 0.000046 ETH');
      expect(card.maxTotalDisplay, isNot(contains('999')));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'confirmation waits for quote and changes primary fee with selected tier',
    (tester) async {
      final wallet = Wallet();
      await mount(tester, wallet);
      expect(
        tester.widget<ConfirmButton>(find.byType(ConfirmButton)).enabled,
        isFalse,
      );
      final quote = fixtures.quotes();
      wallet.response.complete(quote);
      await tester.pumpAndSettle();
      expect(
        tester.widget<ConfirmButton>(find.byType(ConfirmButton)).enabled,
        isTrue,
      );
      expect(
        tester
            .widget<TransactionDetailsCard>(find.byType(TransactionDetailsCard))
            .speedValue,
        'Normal',
      );
      expect(find.text('Gas limit'), findsNothing);
      await tester.ensureVisible(
        find.byKey(const Key('evm-fee-tier-priority')),
      );
      await tester.tap(find.byKey(const Key('evm-fee-tier-priority')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TransactionDetailsCard>(find.byType(TransactionDetailsCard))
            .speedValue,
        'Priority',
      );
    },
  );
  testWidgets('expired approval refreshes fees and requires another review', (
    tester,
  ) async {
    final wallet = Wallet();
    await mount(tester, wallet);
    wallet.refreshed = fixtures.quotes();
    wallet.response.complete(
      fixtures.quotes(
        quotedAt: DateTime.now().subtract(const Duration(seconds: 31)),
      ),
    );
    await tester.pumpAndSettle();
    tester.widget<ConfirmButton>(find.byType(ConfirmButton)).onPressed();
    await tester.pumpAndSettle();
    expect(wallet.calls, 2);
    expect(
      find.text(
        'Network fees changed. Review the updated fee and confirm again.',
      ),
      findsOneWidget,
    );
    expect(find.byType(TransferConfirmationScreen), findsOneWidget);
    expect(
      tester.widget<ConfirmButton>(find.byType(ConfirmButton)).isLoading,
      isFalse,
    );
  });
  testWidgets('invalid fee response keeps confirmation disabled', (
    tester,
  ) async {
    final wallet = Wallet();
    await mount(tester, wallet);
    wallet.response.completeError(
      const EvmFeeQuoteException('Invalid network fee response'),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<ConfirmButton>(find.byType(ConfirmButton)).enabled,
      isFalse,
    );
    expect(find.byKey(const Key('evm-fee-tier-normal')), findsNothing);
  });
  testWidgets('equal fees omit meaningless primary Speed row', (tester) async {
    final wallet = Wallet();
    await mount(tester, wallet);
    wallet.response.complete(fixtures.quotes(equal: true));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TransactionDetailsCard>(find.byType(TransactionDetailsCard))
          .speedValue,
      isNull,
    );
    expect(find.byKey(const Key('evm-fee-tiers-equal')), findsOneWidget);
  });
}
