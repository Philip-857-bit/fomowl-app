import 'package:flutter/material.dart';

/// Keep protocol values independent of the surrounding paragraph direction.
class StellarLtrText extends StatelessWidget {
  final String value;
  final String? label;
  final TextStyle? style;
  const StellarLtrText(this.value, {super.key, this.label, this.style});
  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Text(
      stellarIsolate(value),
      style: style,
      softWrap: true,
      semanticsLabel: label == null ? value : '$label, $value',
    ),
  );
}

String stellarIsolate(String value) => '\u2066$value\u2069';

String stellarAmount(BigInt? stroops, String unknown, {String unit = 'XLM'}) {
  if (stroops == null) return unknown;
  final digits = stroops.abs().toString().padLeft(8, '0');
  final cut = digits.length - 7;
  final fraction = digits.substring(cut).replaceFirst(RegExp(r'0+$'), '');
  return '${stroops.isNegative ? '-' : ''}${digits.substring(0, cut)}${fraction.isEmpty ? '' : '.$fraction'} $unit';
}
