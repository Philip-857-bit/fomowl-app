import 'package:flutter/material.dart';
import '../../../../l10n/app_localizations.dart';
import 'stellar_ltr_text.dart';

class MemoDisplay extends StatelessWidget {
  final String value;
  const MemoDisplay(this.value, {super.key});
  @override
  Widget build(BuildContext context) {
    final label = AppLocalizations.of(context).stellarMemo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label),
        StellarLtrText(value, label: label),
      ],
    );
  }
}
