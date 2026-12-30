import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/l10n/app_localizations.dart';
import 'package:fomowl_wallet/models/network_entry.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/screens/home/widgets/network_selector_sheet.dart';
import 'package:fomowl_wallet/theme/app_chain_theme.dart';

void main() {
  testWidgets(
    'NetworkSelectorSheet renders, searches, and selects Stellar entries',
    (tester) async {
      NetworkEntry? selected;
      final pubnet = StellarNetworkEntry(StellarNetwork.pubnet);
      final testnet = StellarNetworkEntry(StellarNetwork.testnet);

      expect(pubnet.identitySymbol, 'XLM');
      expect(pubnet.logoUrl, 'assets/images/chains/stellar.svg');
      expect(AppChainTheme.forNetwork(pubnet), AppChainTheme.stellar);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: NetworkSelectorSheet(
              entries: [pubnet, testnet],
              activeNetworkKey: pubnet.networkKey,
              onSelect: (entry) => selected = entry,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Stellar'), findsOneWidget);
      expect(find.text('Stellar · XLM & USDC'), findsOneWidget);
      expect(find.text('Stellar Testnet'), findsOneWidget);
      expect(find.text('Stellar Testnet · XLM'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('network-search-field')),
        'xlm',
      );
      await tester.pumpAndSettle();
      expect(find.text('Stellar'), findsOneWidget);

      await tester.tap(find.text('Stellar Testnet'));
      await tester.pumpAndSettle();
      expect(selected, same(testnet));
    },
  );
}
