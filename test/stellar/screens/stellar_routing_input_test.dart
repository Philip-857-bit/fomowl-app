import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/screens/wallet/stellar/send/stellar_routing_input.dart';

void main() {
  test('scans and edits clear prior routing but cursor moves do not', () {
    final input = StellarRoutingInput();
    addTearDown(input.dispose);
    input.address.text = 'first';
    input.kind = StellarMemoType.text;
    input.memo.text = ' 0042 ';
    input.address.selection = const TextSelection.collapsed(offset: 1);
    expect(input.memo.text, ' 0042 ');
    input.applyScan('second');
    expect(input.kind, StellarMemoType.none);
    expect(input.memo.text, isEmpty);
    input.ack = true;
    input.address.text = 'third';
    expect(input.ack, isFalse);
  });
}
