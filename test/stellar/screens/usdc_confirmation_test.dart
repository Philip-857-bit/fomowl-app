import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:fomowl_wallet/l10n/app_localizations.dart';
import 'package:fomowl_wallet/l10n/owllet_delegates.dart';
import 'package:fomowl_wallet/models/stellar/transaction.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/screens/wallet/stellar/review/stellar_confirmation.dart';
import 'package:fomowl_wallet/screens/wallet/widgets/transfer_confirmation/confirm_button.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_intent_service.dart';
import '../account/reserve_samples.dart';
import '../transfers/send_gate_property_test.dart' show usdc;

void main() {
  testWidgets(
    'high fee needs explicit permission on every revised USDC review',
    (tester) async {
      GoogleFonts.config.allowRuntimeFetching = false;
      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: owlletDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(),
        ),
      );
      final context = tester.element(find.byType(Scaffold));
      final l = AppLocalizations.of(context);
      final fee = BigInt.from(10001);
      final StellarReview review = (
        intent: (
          intentId: 'test',
          source: 'source',
          network: network,
          sequence: BigInt.one,
          feePerOperation: fee,
          confirmedMaxFee: fee,
          maxTime: BigInt.from(100),
          summary: (
            destination: null,
            operation: StellarOperation.changeTrust,
            asset: usdc,
            amountOrLimit: StellarNumbers.maxI64,
            memo: MemoInput(StellarMemoType.none, '', MemoOrigin.manual),
          ),
        ),
        flag: null,
        highFee: true,
        warnDelay: true,
        duplicate: true,
      );
      for (final changed in [false, true]) {
        final result = confirmStellarReview(
          context,
          review,
          params(5000000),
          changed: changed,
        );
        await tester.pumpAndSettle();
        expect(find.text(l.stellarDuplicate), findsOneWidget);
        expect(find.text(usdc.issuer), findsNothing);
        await tester.tap(find.text(l.continue_));
        await tester.pumpAndSettle();
        expect(
          find.text(l.stellarChanged),
          changed ? findsOneWidget : findsNothing,
        );
        expect(find.text(l.stellarDuplicate), findsOneWidget);
        expect(find.text(l.stellarDelay), findsOneWidget);
        expect(find.text(usdc.issuer), findsOneWidget);
        final button = find.byType(ConfirmButton);
        expect(tester.widget<ConfirmButton>(button).enabled, isFalse);
        await tester.ensureVisible(find.byType(Checkbox));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(Checkbox));
        await tester.pumpAndSettle();
        expect(tester.widget<ConfirmButton>(button).enabled, isTrue);
        await tester.ensureVisible(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
        expect(await result, isFalse);
      }
    },
  );
}
