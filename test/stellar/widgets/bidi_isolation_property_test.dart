import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/screens/wallet/stellar/widgets/stellar_ltr_text.dart';

void main() {
  test('Property 37: presentation isolates preserve every code unit', () {
    for (final prefix in ['G', 'M', '٠١٢', '測試', '  00', '\u2069', '🦉', '']) {
      for (var i = 0; i < 128; i++) {
        final raw = '$prefix$i  ';
        final view = stellarIsolate(raw);
        expect(view.codeUnitAt(0), 0x2066);
        expect(view.codeUnitAt(view.length - 1), 0x2069);
        expect(view.substring(1, view.length - 1), raw);
      }
    }
  });
}
