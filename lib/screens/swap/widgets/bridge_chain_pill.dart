import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../widgets/chain_logo_image.dart';
import 'swap_figma_icons.dart';

class BridgeCard extends StatelessWidget {
  final String label;
  final String chainName;
  final String? chainLogoUrl;
  final Widget? chainLogoWidget;
  final int? chainId;
  final VoidCallback? onSelectChain;
  final Widget child;

  const BridgeCard({
    super.key,
    required this.label,
    required this.chainName,
    required this.chainLogoUrl,
    this.chainLogoWidget,
    this.chainId,
    required this.onSelectChain,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: const Color(0xFF151C24),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0x0DFFFFFF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  label,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: const Color(0xFFB2B5BD),
                    letterSpacing: 0.8,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              BridgeChainPill(
                name: chainName,
                logoUrl: chainLogoUrl,
                logoWidget: chainLogoWidget,
                chainId: chainId,
                onTap: onSelectChain,
              ),
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

class BridgeChainPill extends StatelessWidget {
  final String name;
  final String? logoUrl;
  final Widget? logoWidget;
  final int? chainId;
  final VoidCallback? onTap;

  const BridgeChainPill({
    super.key,
    required this.name,
    required this.logoUrl,
    this.logoWidget,
    this.chainId,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: const Color(0xFF1A222B),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: const Color(0x1AFFFFFF)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            BridgeChainLogoDot(
              url: logoUrl,
              logoWidget: logoWidget,
              chainId: chainId,
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 130),
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(width: 8),
            const FigmaDropdownIcon(width: 6, color: Color(0xFFC8C6C5)),
          ],
        ),
      ),
    );
  }
}

class BridgeChainLogoDot extends StatelessWidget {
  final String? url;
  final Widget? logoWidget;
  final int? chainId;

  const BridgeChainLogoDot({
    super.key,
    this.url,
    this.logoWidget,
    this.chainId,
  });

  @override
  Widget build(BuildContext context) {
    if (logoWidget != null) {
      return SizedBox(width: 20, height: 20, child: Center(child: logoWidget));
    }
    const fallback = SizedBox(
      width: 20,
      height: 20,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Color(0xFF2A2A2A),
          shape: BoxShape.circle,
        ),
        child: Icon(Icons.language, color: Color(0xFFC8C6C5), size: 12),
      ),
    );
    final trimmed = url?.trim() ?? '';
    if (trimmed.startsWith('assets/')) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.asset(
          trimmed,
          width: 20,
          height: 20,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => fallback,
        ),
      );
    }
    if (chainId != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: ChainLogoImage(
          chainId: chainId!,
          logoUrl: trimmed.isEmpty ? null : trimmed,
          width: 20,
          height: 20,
          fit: BoxFit.cover,
          fallback: fallback,
        ),
      );
    }
    if (trimmed.isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        trimmed,
        width: 20,
        height: 20,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}
