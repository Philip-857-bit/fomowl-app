import 'package:flutter/widgets.dart';
import '../../../../models/stellar/values.dart';

/// A memo and the no-memo acknowledgement belong to one destination only.
class StellarRoutingInput extends ChangeNotifier {
  final address = TextEditingController();
  final memo = TextEditingController();
  StellarMemoType kind = StellarMemoType.none;
  bool ack = false;
  String _previous = '';
  StellarRoutingInput() {
    address.addListener(_changed);
  }
  void _changed() {
    if (_previous == address.text) return;
    _previous = address.text;
    memo.clear();
    kind = StellarMemoType.none;
    ack = false;
    notifyListeners();
  }

  void applyScan(String raw) {
    address.text = raw;
  }

  @override
  void dispose() {
    address.dispose();
    memo.dispose();
    super.dispose();
  }
}
