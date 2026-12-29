import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/account.dart';
import 'package:fomowl_wallet/screens/wallet/stellar/receive/stellar_receive_view_model.dart';
import 'package:fomowl_wallet/screens/wallet/stellar/widgets/stellar_ltr_text.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_activation.dart';
import '../account/reserve_samples.dart';
import '../transfers/send_gate_property_test.dart' show assets, wallet;
import 'stellar_receive_test.dart' show address, target;

void main() {
  test(
    'Property 43: unavailable and stale observations never become zero or absent',
    () {
      for (var age = 31; age < 160; age++) {
        for (final a in [
          AccountUnavailable(network, address),
          AccountAbsent(network, address, observed(age)),
          wallet(address, 0, age: age, line: true),
        ]) {
          final view = StellarReceiveViewModel.from(target, (
            account: a,
            ledger: params(10),
            assets: assets,
            stats: null,
          ), now);
          expect(view.activation, ActivationState.activationUnknown);
          expect(view.minimum, isNull);
          expect(stellarAmount(view.minimum, 'unknown'), 'unknown');
          expect(view.usdc, isFalse);
        }
      }
      expect(stellarAmount(BigInt.zero, 'unknown'), '0 XLM');
      expect(stellarAmount(BigInt.one, 'unknown'), '0.0000001 XLM');
      expect(
        stellarAmount(BigInt.parse('9223372036854775807'), 'unknown'),
        '922337203685.4775807 XLM',
      );
    },
  );
}
