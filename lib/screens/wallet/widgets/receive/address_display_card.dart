import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../constants/app_colors.dart';

class AddressDisplayCard extends StatelessWidget {
  final String value;
  final Widget? addressContent;
  final String? copyLabel;
  final bool isInterTransfer;
  final VoidCallback onCopy;
  final Color? accentColor;

  const AddressDisplayCard({
    super.key,
    required this.value,
    this.addressContent,
    this.copyLabel,
    required this.isInterTransfer,
    required this.onCopy,
    this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final badgeAccent = accentColor ?? AppColors.accentRed;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Row(
        children: [
          Expanded(
            child:
                addressContent ??
                Text(
                  value,
                  style: GoogleFonts.robotoMono(
                    fontSize: isInterTransfer ? 13 : 11,
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
          ),
          const SizedBox(width: 12),
          Semantics(
            button: true,
            label: copyLabel,
            child: GestureDetector(
              onTap: onCopy,
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: badgeAccent.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.copy,
                  color: badgeAccent,
                  size: 18,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
