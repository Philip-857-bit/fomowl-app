import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/l10n/app_localizations.dart';
import 'package:fomowl_wallet/screens/auth/unlock_screen.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureStorageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  const localAuthChannel = MethodChannel('plugins.flutter.io/local_auth');

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (_) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(localAuthChannel, (call) async {
          if (call.method == 'isDeviceSupported' ||
              call.method == 'canCheckBiometrics') {
            return false;
          }
          if (call.method == 'getAvailableBiometrics') {
            return <String>[];
          }
          return false;
        });
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(localAuthChannel, null);
  });

  Future<PopScope<dynamic>> pumpUnlockWithArgs(
    WidgetTester tester,
    Object? arguments,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        onGenerateInitialRoutes: (_) => <Route<dynamic>>[
          MaterialPageRoute<dynamic>(
            settings: RouteSettings(name: '/unlock', arguments: arguments),
            builder: (_) => const UnlockScreen(),
          ),
        ],
        onGenerateRoute: (_) =>
            MaterialPageRoute<dynamic>(builder: (_) => const UnlockScreen()),
      ),
    );
    await tester.pump();
    return tester.widget<PopScope<dynamic>>(find.byType(PopScope<dynamic>));
  }

  testWidgets('UnlockScreen blocks system back on cold start (no args)', (
    tester,
  ) async {
    final popScope = await pumpUnlockWithArgs(tester, null);
    expect(popScope.canPop, isFalse);
  });

  testWidgets('UnlockScreen blocks system back on warm resume app lock', (
    tester,
  ) async {
    final popScope = await pumpUnlockWithArgs(tester, const <String, dynamic>{
      'returnToPrevious': true,
      'blockBack': true,
    });
    expect(popScope.canPop, isFalse);
  });

  testWidgets(
    'UnlockScreen allows back cancellation when opened via requestWalletUnlock',
    (tester) async {
      final popScope = await pumpUnlockWithArgs(tester, const <String, dynamic>{
        'returnToPrevious': true,
      });
      expect(popScope.canPop, isTrue);
    },
  );
}
