import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../constants/app_colors.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/stellar/network.dart';

class NetworkBadge extends StatelessWidget {
  final StellarNetwork network;
  const NetworkBadge(this.network, {super.key});
  @override
  Widget build(BuildContext context) {
    final test = network == StellarNetwork.testnet;
    return Text(
      test
          ? 'Stellar · ${AppLocalizations.of(context).stellarTestnet}'
          : 'Stellar',
      style: GoogleFonts.outfit(
        color: test ? AppColors.warning : Colors.white70,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}
