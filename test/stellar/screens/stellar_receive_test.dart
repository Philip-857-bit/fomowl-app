import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:fomowl_wallet/l10n/app_localizations.dart';
import 'package:fomowl_wallet/models/stellar/account.dart';
import 'package:fomowl_wallet/l10n/owllet_delegates.dart';
import 'package:fomowl_wallet/screens/wallet/stellar/receive/stellar_receive_content.dart';
import 'package:fomowl_wallet/screens/wallet/stellar/receive/stellar_receive_view_model.dart';
import 'package:fomowl_wallet/screens/wallet/widgets/receive/address_display_card.dart';
import 'package:fomowl_wallet/screens/wallet/widgets/receive/qr_code_card.dart';
import 'package:fomowl_wallet/screens/wallet/widgets/receive/receive_action_buttons.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_activation.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_receive_service.dart';
import '../account/reserve_samples.dart';
import '../transfers/send_gate_property_test.dart' show wallet, assets;

const address = 'GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6';
final target = (
  wallet: 'wallet',
  address: address,
  generation: Object(),
  network: network,
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  test('USDC needs the correct account and fresh authorized capacity', () {
    StellarReceiveViewModel model(StellarAccountState account) =>
        StellarReceiveViewModel.from(target, (
          account: account,
          ledger: params(5000000),
          assets: assets,
          stats: null,
        ), now);
    expect(model(wallet(address, 0, line: true)).usdc, isTrue);
    expect(
      model(wallet(address, 0, line: true, authorized: false)).usdc,
      isFalse,
    );
    expect(model(wallet(address, 0, line: true, balance: 200)).usdc, isFalse);
    expect(model(wallet(address, 0, line: true, age: 31)).usdc, isFalse);
    expect(model(wallet('other', 0, line: true)).usdc, isFalse);
    final absent = model(AccountAbsent(network, address, observed()));
    expect(absent.minimum, BigInt.from(10000000));
    expect(absent.activation, ActivationState.unactivated);
    expect(model(AccountUnavailable(network, address)).minimum, isNull);
  });
  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('existing receive controls in $locale at large text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var copy = 0, share = 0, refresh = 0;
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: owlletDelegates,
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2.5)),
              child: SingleChildScrollView(
                child: StellarReceiveContent(
                  target: target,
                  checked: false,
                  busy: false,
                  evidence: null,
                  onCopy: () => copy++,
                  onShare: (_) => share++,
                  onRefresh: () => refresh++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.widget<QrCodeCard>(find.byType(QrCodeCard)).data, address);
      expect(
        tester
            .widget<AddressDisplayCard>(find.byType(AddressDisplayCard))
            .value,
        address,
      );
      final buttons = tester.widget<ReceiveActionButtons>(
        find.byType(ReceiveActionButtons),
      );
      buttons.onCopy();
      buttons.onShare();
      expect([copy, share, refresh], [1, 1, 0]);
    });
  }
}
