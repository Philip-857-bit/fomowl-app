import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../l10n/app_localizations.dart';

class AddressChunks extends StatelessWidget {
  final String address;
  const AddressChunks(this.address, {super.key});
  @override
  Widget build(BuildContext context) {
    final label = AppLocalizations.of(context).stellarAddress;
    return Semantics(
      label: '$label, $address',
      textDirection: TextDirection.ltr,
      excludeSemantics: true,
      child: Wrap(
        textDirection: TextDirection.ltr,
        alignment: WrapAlignment.center,
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final chunk in RegExp(r'.{1,4}').allMatches(address))
            Text(
              chunk[0]!,
              textDirection: TextDirection.ltr,
              style: GoogleFonts.robotoMono(fontSize: 13, color: Colors.white),
            ),
        ],
      ),
    );
  }
}
