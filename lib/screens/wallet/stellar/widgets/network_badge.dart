import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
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
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipOval(
          child: SvgPicture.asset(
            'assets/images/chains/stellar.svg',
            width: 16,
            height: 16,
            fit: BoxFit.cover,
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            test
                ? 'Stellar · ${AppLocalizations.of(context).stellarTestnet}'
                : 'Stellar',
            style: GoogleFonts.outfit(
              color: test ? AppColors.warning : Colors.white70,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
