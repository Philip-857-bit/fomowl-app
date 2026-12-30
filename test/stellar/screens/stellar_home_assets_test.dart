import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:fomowl_wallet/l10n/app_localizations.dart';
import 'package:fomowl_wallet/l10n/owllet_delegates.dart';
import 'package:fomowl_wallet/models/stellar/account.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/screens/transaction/transaction_processing_screen.dart';
import 'package:fomowl_wallet/screens/wallet/helpers/token_management_query_helper.dart';
import 'package:fomowl_wallet/screens/wallet/stellar/home/stellar_home_assets_section.dart';
import 'package:fomowl_wallet/screens/wallet/stellar/home/stellar_managed_assets_section.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_activation.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_home_balance_service.dart';
import 'package:fomowl_wallet/services/stellar/assets/stellar_asset_verification.dart';
import 'package:fomowl_wallet/services/stellar/assets/stellar_pinned_assets.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_testnet_session.dart';
import '../account/reserve_samples.dart';
import '../transfers/send_gate_property_test.dart' show wallet, assets;
import 'stellar_receive_test.dart' show address, target;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  Widget wrap(Widget child) => MaterialApp(
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: owlletDelegates,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );

  testWidgets('renders empty when snapshot is null', (tester) async {
    await tester.pumpWidget(
      wrap(const StellarHomeAssetsSection(snapshot: null)),
    );
    expect(find.text('STELLAR'), findsNothing);
    expect(find.text('USD COIN'), findsNothing);
  });

  testWidgets('renders unknown values as -- instead of zero', (tester) async {
    final snapshot = StellarHomeSnapshot.fromEvidence(
      target: target,
      evidence: null,
      quotes: const {},
      now: now,
    );
    expect(snapshot.activation, ActivationState.addressAvailable);
    expect(snapshot.totalUsd, isNull);
    await tester.pumpWidget(wrap(StellarHomeAssetsSection(snapshot: snapshot)));
    await tester.pumpAndSettle();
    expect(find.text('STELLAR'), findsOneWidget);
    expect(find.text('\$0.00'), findsNothing);
    expect(find.text('--'), findsWidgets);
  });

  testWidgets('renders XLM and USDC rows with exact USD values', (
    tester,
  ) async {
    final snapshot = StellarHomeSnapshot.fromEvidence(
      target: target,
      evidence: (
        account: wallet(
          address,
          100000000, // 10 XLM
          line: true,
          balance: 250000000, // 25 USDC
          authorized: true,
        ),
        assets: assets,
        ledger: params(5000000),
        stats: null,
      ),
      quotes: const {
        'stellar': (usd: 0.4, change24h: 2.5),
        'usd-coin': (usd: 1.0, change24h: 0.0),
      },
      now: now,
    );
    expect(snapshot.xlmValueUsd, closeTo(4.0, 1e-9));
    expect(snapshot.usdcValueUsd, closeTo(25.0, 1e-9));
    expect(snapshot.totalUsd, closeTo(29.0, 1e-9));
    await tester.pumpWidget(wrap(StellarHomeAssetsSection(snapshot: snapshot)));
    await tester.pumpAndSettle();
    expect(find.text('STELLAR'), findsOneWidget);
    expect(find.text('USD COIN'), findsOneWidget);
    expect(find.text('+2.50%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'transaction processing renders Stellar submitting and festive confirmed states',
    (tester) async {
      final hash = 'a' * 64;
      final url = stellarExplorerTxUrl(StellarNetwork.pubnet, hash);
      expect(url, 'https://stellar.expert/explorer/public/tx/$hash');
      expect(
        stellarExplorerTxUrl(StellarNetwork.testnet, hash),
        'https://stellar.expert/explorer/testnet/tx/$hash',
      );

      final controller = TransactionProgressController(
        flow: TransactionProgressFlow.transfer,
      )..setSwapSubmitting();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: owlletDelegates,
          onGenerateRoute: (settings) => MaterialPageRoute<void>(
            settings: RouteSettings(
              name: '/transaction-processing',
              arguments: TransactionProcessingArguments(
                controller: controller,
                networkKey: StellarNetwork.pubnet.networkKey,
              ),
            ),
            builder: (_) =>
                const TransactionProcessingScreen(festiveOverride: true),
          ),
        ),
      );
      await tester.pump();
      final context = tester.element(find.byType(TransactionProcessingScreen));
      final l = AppLocalizations.of(context);
      expect(
        find.byKey(const Key('transaction-processing-primary-button')),
        findsOneWidget,
      );
      expect(find.text(l.transactionDetails), findsOneWidget);
      expect(tester.takeException(), isNull);

      controller.setSubmitted(reference: hash, detailsUrl: url);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(l.transactionSubmittedTitle), findsOneWidget);
      expect(
        find.byKey(const Key('transaction-submission-result')),
        findsOneWidget,
      );
      expect(find.text(l.viewOnExplorer), findsOneWidget);
      expect(tester.takeException(), isNull);

      controller.setConfirmed(reference: hash, detailsUrl: url);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.byKey(const ValueKey<String>('transaction-success-festive')),
        findsOneWidget,
      );
      expect(find.text(l.viewOnExplorer), findsOneWidget);
      expect(find.text(l.closeLabel), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'multi-asset snapshot renders EURC and PYUSD in Home and Token Management',
    (tester) async {
      final eurc = pinnedEurc(target.network);
      final pyusd = pinnedPyusd(target.network);
      final usdc = pinnedUsdc(target.network);
      final multiAssets = StellarAssetVerification(target.network, [
        usdc,
        eurc,
        pyusd,
      ], report: (_) {});
      final account = ActiveStellarAccount(
        target.network,
        address,
        observedLedger: observed(),
        sequence: BigInt.one,
        subentryCount: 2,
        numSponsoring: 0,
        numSponsored: 0,
        balances: [
          (
            asset: StellarAsset.native,
            balance: BigInt.from(100000000),
            buyingLiabilities: BigInt.zero,
            sellingLiabilities: BigInt.zero,
            trustline: null,
          ),
          (
            asset: eurc,
            balance: BigInt.from(50000000),
            buyingLiabilities: BigInt.zero,
            sellingLiabilities: BigInt.zero,
            trustline: (
              limit: StellarNumbers.maxI64,
              authorization: TrustlineAuthorization.authorized,
              authRequired: false,
              authRevocable: true,
              clawbackEnabled: false,
            ),
          ),
          (
            asset: pyusd,
            balance: BigInt.from(20000000),
            buyingLiabilities: BigInt.zero,
            sellingLiabilities: BigInt.zero,
            trustline: (
              limit: StellarNumbers.maxI64,
              authorization: TrustlineAuthorization.authorized,
              authRequired: false,
              authRevocable: true,
              clawbackEnabled: true,
            ),
          ),
        ],
        signers: const [],
        thresholds: (masterWeight: 1, low: 1, medium: 1, high: 1),
      );
      final snapshot = StellarHomeSnapshot.fromEvidence(
        target: target,
        evidence: (
          account: account,
          assets: multiAssets,
          ledger: params(5000000),
          stats: null,
        ),
        quotes: const {
          'stellar': (usd: 0.4, change24h: 1.0),
          'euro-coin': (usd: 1.1, change24h: 0.1),
          'paypal-usd': (usd: 1.0, change24h: 0.0),
        },
        now: now,
      );
      expect(snapshot.issuedAssets.length, 2);
      expect(snapshot.totalUsd, closeTo(4.0 + 5.5 + 2.0, 1e-9));
      await tester.pumpWidget(
        wrap(
          Column(
            children: [
              StellarHomeAssetsSection(snapshot: snapshot),
              StellarManagedAssetsSection(
                query: 'pyusd',
                initialSnapshot: snapshot,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('EURO COIN'), findsOneWidget);
      expect(find.text('PAYPAL USD'), findsOneWidget);
      expect(find.text('PayPal USD'), findsOneWidget);
      expect(find.text('Clawback'), findsOneWidget);
      expect(find.text('Euro Coin'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'parseStellarAssetQuery accepts CODE:ISSUER and rejects malformed queries',
    () {
      const issuer = 'GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN';
      final parsed = TokenManagementQueryHelper.parseStellarAssetQuery(
        'AQUA:$issuer',
      );
      expect(parsed, isNotNull);
      expect(parsed!.code, 'AQUA');
      expect(parsed.issuer, issuer);
      expect(TokenManagementQueryHelper.parseStellarAssetQuery('AQUA'), isNull);
      expect(
        TokenManagementQueryHelper.parseStellarAssetQuery('AQUA:invalid'),
        isNull,
      );
    },
  );
}
