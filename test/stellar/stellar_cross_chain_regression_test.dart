import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fomowl_wallet/features/shell/app_shell_controller.dart';
import 'package:fomowl_wallet/features/shell/app_shell_screen.dart';
import 'package:fomowl_wallet/l10n/app_localizations.dart';
import 'package:fomowl_wallet/models/chain.dart';
import 'package:fomowl_wallet/models/home/home_portfolio_data.dart';
import 'package:fomowl_wallet/models/network_entry.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/token.dart';
import 'package:fomowl_wallet/models/wallet_account.dart';
import 'package:fomowl_wallet/screens/home/stellar_portfolio_section.dart';
import 'package:fomowl_wallet/screens/home/widgets/network_selector_sheet.dart';
import 'package:fomowl_wallet/screens/home/widgets/whats_new_sheet.dart';
import 'package:fomowl_wallet/screens/profile/widgets/stellar_network_preference_tile.dart';
import 'package:fomowl_wallet/screens/wallet/stellar/home/stellar_home_assets_section.dart';
import 'package:fomowl_wallet/services/app_release_checker.dart';
import 'package:fomowl_wallet/services/blockchain/bitcoin_catalog.dart';
import 'package:fomowl_wallet/services/blockchain_service.dart';
import 'package:fomowl_wallet/services/release_notes_service.dart';
import 'package:fomowl_wallet/services/runtime_config_service.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_activation.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_home_balance_service.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_rollout_policy.dart';
import 'package:fomowl_wallet/services/wallet_service.dart';
import 'package:fomowl_wallet/theme/app_chain_theme.dart';
import 'package:fomowl_wallet/utils/token_trust_utils.dart';
import 'package:fomowl_wallet/widgets/bitcoin_capability_gate.dart';

class _EmptyReleaseNotesService extends ReleaseNotesService {
  final AppReleaseInfo? info;
  _EmptyReleaseNotesService(this.info);
  @override
  Future<AppReleaseInfo?> fetchReleaseInfo() async => info;
}

class _FakeStellarBlockchain extends ChangeNotifier
    implements BlockchainService {
  StellarNetwork? _stellarView;
  ChainFamily _activeFamily = ChainFamily.bitcoin;
  String _activeNetworkKey = 'bitcoin:mainnet';
  bool _stellarEnabled = true;

  @override
  StellarNetwork? get activeStellarViewNetwork => _stellarView;

  @override
  ChainFamily get activeFamily => _activeFamily;

  @override
  String get activeNetworkKey => _activeNetworkKey;

  @override
  String get activeViewNetworkKey =>
      _stellarView?.networkKey ?? _activeNetworkKey;

  @override
  String get activeViewNetworkName => switch (_stellarView) {
    StellarNetwork.pubnet => 'Stellar',
    StellarNetwork.testnet => 'Stellar Testnet',
    null => 'Bitcoin',
  };

  @override
  bool get stellarNetworkEnabled => _stellarEnabled;

  @override
  String get activeWalletAddress =>
      '0x1111111111111111111111111111111111111111';

  @override
  void setActiveStellarViewNetwork(StellarNetwork? network) {
    _stellarView = network;
    notifyListeners();
  }

  @override
  Future<void> setStellarNetworkEnabled(bool enabled) async {
    _stellarEnabled = enabled;
    if (!enabled) _stellarView = null;
    notifyListeners();
  }

  void setUnderlying(ChainFamily family, String key) {
    _activeFamily = family;
    _activeNetworkKey = key;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

StellarHomeSnapshot _snapshot(StellarNetwork network) => StellarHomeSnapshot(
  target: (
    wallet: '0x1111111111111111111111111111111111111111',
    network: network,
    address: 'GB6NVEN5HSUBKMYCE5ZOWSK5K23TBWRUQLZY3KNMXUZ3AQ2ESC4MY4AQ',
    generation: Object(),
  ),
  evidence: null,
  activation: ActivationState.unactivated,
  reserves: null,
  xlmBalanceStroops: BigInt.zero,
  usdcBalanceStroops: null,
  hasUsdcTrustline: false,
  usdcAuthorized: false,
  xlmPriceUsd: 0.25,
  xlmChange24h: -1.38,
  usdcPriceUsd: 1.0,
  usdcChange24h: 0.0,
  totalUsd: 0.0,
  unavailable: false,
  fetchedAt: DateTime(2026, 12, 31),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('NetworkSelectorSheet puts Stellar in the top 3 chains', (
    tester,
  ) async {
    final entries = <NetworkEntry>[
      EvmNetworkEntry(
        const EvmChain(chainId: 8453, name: 'Base', symbol: 'ETH', rpcUrl: ''),
      ),
      EvmNetworkEntry(
        const EvmChain(chainId: 56, name: 'BNB', symbol: 'BNB', rpcUrl: ''),
      ),
      EvmNetworkEntry(
        const EvmChain(chainId: 1, name: 'Ethereum', symbol: 'ETH', rpcUrl: ''),
      ),
      BitcoinNetworkEntry(BitcoinCatalog.mainnet),
      StellarNetworkEntry(StellarNetwork.pubnet),
    ];

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: NetworkSelectorSheet(
            entries: entries,
            activeNetworkKey: 'evm:8453',
            onSelect: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final btcY = tester.getTopLeft(find.text('Bitcoin · BTC')).dy;
    final ethY = tester.getTopLeft(find.text('Ethereum Chain')).dy;
    final xlmY = tester.getTopLeft(find.text('Stellar')).dy;
    final baseY = tester.getTopLeft(find.text('Base Chain')).dy;

    expect(btcY, lessThan(ethY));
    expect(ethY, lessThan(xlmY));
    expect(xlmY, lessThan(baseY));
  });

  testWidgets(
    'StellarHomeAssetsSection omits STELLAR pill on mainnet and shows TESTNET on testnet',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: StellarHomeAssetsSection(
              snapshot: _snapshot(StellarNetwork.pubnet),
            ),
          ),
        ),
      );
      await tester.pump();
      // Mainnet has only the asset name "STELLAR" (1 widget), no duplicate pill.
      expect(find.text('STELLAR'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: StellarHomeAssetsSection(
              snapshot: _snapshot(StellarNetwork.testnet),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('TESTNET'), findsNWidgets(4));
    },
  );

  testWidgets(
    'AppShell shows Swap (not Bridge) on Stellar even when underlying family is Bitcoin and allows dismissing recovery notice',
    (tester) async {
      final blockchain = _FakeStellarBlockchain()
        ..setUnderlying(ChainFamily.bitcoin, 'bitcoin:mainnet')
        ..setActiveStellarViewNetwork(StellarNetwork.pubnet);
      final shell = AppShellController();
      WalletService.discoveryStatus.value = SeedDiscoveryStatus.paused;
      addTearDown(() {
        WalletService.discoveryStatus.value = SeedDiscoveryStatus.idle;
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<BlockchainService>.value(value: blockchain),
            ChangeNotifierProvider<AppShellController>.value(value: shell),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const AppShellScreen(walletPage: SizedBox.shrink()),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Swap'), findsOneWidget);
      expect(find.text('Bridge'), findsNothing);

      // Recovery banner can be dismissed cleanly.
      expect(find.byKey(const Key('recovery-notice-dismiss')), findsOneWidget);
      await tester.tap(find.byKey(const Key('recovery-notice-dismiss')));
      await tester.pump();
      expect(WalletService.discoveryStatus.value, SeedDiscoveryStatus.idle);
      expect(find.byKey(const Key('recovery-notice-dismiss')), findsNothing);
    },
  );

  test(
    'AppReleaseChecker suppresses empty v1.0.0 staging popup on 1.9.1',
    () async {
      SharedPreferences.setMockInitialValues({});
      PackageInfo.setMockInitialValues(
        appName: 'Owllet',
        packageName: 'com.fomowl.owllet',
        version: '1.9.1',
        buildNumber: '63',
        buildSignature: '',
      );
      final checker = AppReleaseChecker(
        releaseNotesService: _EmptyReleaseNotesService(
          const AppReleaseInfo(
            version: '1.0.0',
            minVersion: '1.0.0',
            releaseNotes: [],
          ),
        ),
      );
      final result = await checker.checkForWhatsNew();
      expect(result, isNull);
    },
  );

  testWidgets('WhatsNewSheet never renders hardcoded Robinhood placeholder', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: WhatsNewSheet(
            result: WhatsNewResult(
              installedVersion: '1.9.1',
              serverVersion: '1.9.1',
              releaseNotes: [],
              isUpdateAvailable: false,
              minVersion: '1.0.0',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Robinhood Chain'), findsNothing);
    expect(find.textContaining('AI market signals'), findsNothing);
    expect(find.textContaining('Owllet Wallet Card'), findsNothing);
  });

  testWidgets(
    'StellarNetworkPreferenceTile uses adaptive chain accent color and toggles preference',
    (tester) async {
      final blockchain = _FakeStellarBlockchain()
        ..setUnderlying(ChainFamily.evm, 'evm:8453');
      await tester.pumpWidget(
        ChangeNotifierProvider<BlockchainService>.value(
          value: blockchain,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: StellarNetworkPreferenceTile(
                origin: WalletOrigin.derived,
                wallet: WalletService(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final sw = tester.widget<Switch>(
        find.byKey(const Key('stellar-network-preference')),
      );
      expect(sw.value, isTrue);
      expect(
        sw.activeThumbColor,
        AppChainTheme.forNetworkKey('evm:8453').accentColor,
      );

      await tester.tap(find.byKey(const Key('stellar-network-preference')));
      await tester.pump();
      expect(blockchain.stellarNetworkEnabled, isFalse);
    },
  );

  test(
    'StellarRolloutPolicy admits testnet on staging/non-production only',
    () {
      const policy = RuntimePolicySnapshot(
        stellarEnabled: true,
        stellarTestnetEnabled: true,
        stellarEmergencyShutdown: false,
      );
      expect(
        StellarRolloutPolicy.visibleNetwork(
          policy,
          StellarNetwork.testnet,
          nonProduction: true,
        ),
        isTrue,
      );
      expect(
        StellarRolloutPolicy.visibleNetwork(
          policy,
          StellarNetwork.testnet,
          nonProduction: false,
        ),
        isFalse,
      );
    },
  );

  test(
    'TokenTrustUtils verifies official Stellar USDC/EURC/PYUSD and flags fake USDC',
    () {
      const usdc = Token(
        symbol: 'USDC',
        name: 'USD Coin',
        contractAddress:
            'USDC:GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN',
        balance: 0,
        valueUsd: 0,
        changePercent24h: 0,
        decimals: 7,
      );
      const eurc = Token(
        symbol: 'EURC',
        name: 'Euro Coin',
        contractAddress:
            'EURC:GDHU6WRG4IEQXM5NZ4BMPKOXHW76MZM4Y2IEMFDVXBSDP6SJY4ITNPP2',
        balance: 0,
        valueUsd: 0,
        changePercent24h: 0,
        decimals: 7,
      );
      const pyusd = Token(
        symbol: 'PYUSD',
        name: 'PayPal USD',
        contractAddress:
            'PYUSD:GDQE7IXJ4HUHV6RQHIUPRJSEZE4DRS5WY577O2FY6YQ5LVWZ7JZTU2V5',
        balance: 0,
        valueUsd: 0,
        changePercent24h: 0,
        decimals: 7,
      );
      const fakeUsdc = Token(
        symbol: 'USDC',
        name: 'Fake USDC',
        contractAddress:
            'USDC:GAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAWHF',
        balance: 0,
        valueUsd: 0,
        changePercent24h: 0,
        decimals: 7,
      );
      expect(
        TokenTrustUtils.levelFor(usdc, chainId: -148),
        TokenTrustLevel.verified,
      );
      expect(
        TokenTrustUtils.levelFor(eurc, chainId: -148),
        TokenTrustLevel.verified,
      );
      expect(
        TokenTrustUtils.levelFor(pyusd, chainId: -148),
        TokenTrustLevel.verified,
      );
      expect(
        TokenTrustUtils.levelFor(fakeUsdc, chainId: -148),
        TokenTrustLevel.suspicious,
      );
    },
  );

  testWidgets('StellarHomeAssetsSection renders XLM, USDC, EURC, and PYUSD', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: StellarHomeAssetsSection(
              snapshot: _snapshot(StellarNetwork.pubnet),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('STELLAR'), findsOneWidget);
    expect(find.text('USD COIN'), findsOneWidget);
    expect(find.text('EURO COIN'), findsOneWidget);
    expect(find.text('PAYPAL USD'), findsOneWidget);
  });

  testWidgets(
    'BitcoinCapabilityGate allows Stellar view even when underlying family is Bitcoin',
    (tester) async {
      final blockchain = _FakeStellarBlockchain()
        ..setUnderlying(ChainFamily.bitcoin, 'bitcoin:mainnet')
        ..setActiveStellarViewNetwork(StellarNetwork.pubnet);
      await tester.pumpWidget(
        ChangeNotifierProvider<BlockchainService>.value(
          value: blockchain,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: BitcoinCapabilityGate(
              feature: 'Custom tokens',
              builder: (_) => const Text('STELLAR_ALLOWED'),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('STELLAR_ALLOWED'), findsOneWidget);
    },
  );

  test(
    'mergeStellarPortfolioSection merges Stellar alongside other chains',
    () {
      final existing = [
        HomePortfolioSection(
          chain: const EvmChain(
            chainId: 8453,
            name: 'Base',
            symbol: 'ETH',
            rpcUrl: '',
          ),
          tokens: const [
            Token(
              symbol: 'ETH',
              name: 'Ethereum',
              balance: 1,
              valueUsd: 2000,
              changePercent24h: 0,
            ),
          ],
        ),
      ];
      final merged = mergeStellarPortfolioSection(
        existing,
        snapshot: _snapshot(StellarNetwork.pubnet),
        enabled: true,
      );
      expect(merged.map((s) => s.chain.name), containsAll(['Base', 'Stellar']));
      expect(merged, hasLength(2));
    },
  );
}
