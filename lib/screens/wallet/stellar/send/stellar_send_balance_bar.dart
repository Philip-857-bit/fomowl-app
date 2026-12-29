import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../constants/app_colors.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/stellar/account.dart';
import '../../../../models/stellar/network.dart';
import '../../../../services/stellar/account/stellar_receive_service.dart';
import '../../../../services/stellar/account/stellar_reserves.dart';
import '../../../../services/stellar/assets/stellar_pinned_assets.dart';
import '../../../../services/stellar/transfers/stellar_fee_policy.dart';
import '../../../../widgets/token_icon.dart';
import '../../widgets/send/amount_font_fit.dart';
import '../widgets/stellar_ltr_text.dart';

/// Exact BigInt max spendable amount in stroops. Null when unknown or stale.
BigInt? maxSendableStroops({
  required DepositEvidence? evidence,
  required StellarNetwork network,
  required bool usdc,
  required DateTime now,
}) {
  final account = evidence?.account;
  if (evidence == null || account is! ActiveStellarAccount || account.network != network) {
    return null;
  }
  if (!freshLedger(account.observedLedger, now, const Duration(seconds: 30))) return null;
  if (usdc) {
    final asset = pinnedUsdc(network);
    if (!evidence.assets.isVerified(asset)) return null;
    final lines = account.balances.where((b) => b.asset == asset);
    if (lines.length != 1) return null;
    return lines.single.trustline?.authorization == TrustlineAuthorization.authorized
        ? spendableAsset(lines.single) : null;
  }
  final ledger = evidence.ledger;
  if (ledger == null) return null;
  final reserves = StellarReserves.compute(account, ledger, now: now);
  final quote = quoteFee(network, now, ledger: ledger, stats: evidence.stats);
  if (reserves == null || quote == null) return null;
  final net = reserves.spendable - quote.maximumFee;
  return net.isNegative ? BigInt.zero : net;
}

/// Exact BigInt percentage of [max] in stroops.
BigInt? percentageSendableStroops({required BigInt? max, required int percentage}) =>
    max == null ? null : percentage == 100 ? max : (max * BigInt.from(percentage)) ~/ BigInt.from(100);

/// Formats stroops as an exact decimal string without trailing zeros.
String formatEditableStroops(BigInt stroops) {
  final negative = stroops.isNegative;
  final digits = stroops.abs().toString().padLeft(8, '0');
  final cut = digits.length - 7;
  final whole = digits.substring(0, cut);
  final fraction = digits.substring(cut).replaceFirst(RegExp(r'0+$'), '');
  return '${negative ? '-' : ''}$whole${fraction.isEmpty ? '' : '.$fraction'}';
}

/// Matches `SendTokenScreen`'s `ASSET` card (`#13161B`, `#2A333D`, radius 14).
class StellarTokenSelectorCard extends StatelessWidget {
  final StellarNetwork network;
  final bool usdc;
  final Color accentColor;
  final ValueChanged<bool> onSelectUsdc;

  const StellarTokenSelectorCard({
    super.key,
    required this.network,
    required this.usdc,
    this.accentColor = AppColors.accentRed,
    required this.onSelectUsdc,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final symbol = usdc ? 'USDC' : 'XLM';
    final netName = network == StellarNetwork.testnet
        ? 'Stellar · ${l.stellarTestnet}'
        : 'Stellar';
    return GestureDetector(
      onTap: () => _openPicker(context, l, netName),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: const Color(0xFF13161B),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFF2A333D)),
        ),
        child: Row(
          children: [
            TokenIcon(
              tokenSymbol: symbol,
              size: 38,
              backgroundColor: AppColors.canvasDark,
              customChainBadgeAsset: usdc ? 'assets/images/chains/stellar.svg' : null,
            ),
            const SizedBox(width: 12),
            Text(
              symbol,
              style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.white),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${l.networkLabel}: $netName',
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(fontSize: 13, color: const Color(0xFF94A3B8)),
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.arrow_forward_ios, size: 12, color: Color(0xFF94A3B8)),
          ],
        ),
      ),
    );
  }

  void _openPicker(BuildContext context, AppLocalizations l, String netName) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.cardDark,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(width: 48, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(99))),
              const SizedBox(height: 16),
              Text(l.selectTokenTitle, style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white)),
              const SizedBox(height: 12),
              for (final item in const [(false, 'XLM', 'Stellar'), (true, 'USDC', 'USD Coin')])
                ListTile(
                  leading: TokenIcon(
                    tokenSymbol: item.$2,
                    size: 38,
                    backgroundColor: AppColors.canvasDark,
                    customChainBadgeAsset: item.$1 ? 'assets/images/chains/stellar.svg' : null,
                  ),
                  title: Text(item.$3, style: GoogleFonts.inter(fontWeight: FontWeight.w600, color: Colors.white)),
                  subtitle: Text('${item.$2} · $netName', style: GoogleFonts.inter(fontSize: 12, color: Colors.white54)),
                  trailing: usdc == item.$1 ? Icon(Icons.check_rounded, color: accentColor) : null,
                  onTap: () { Navigator.pop(sheet); onSelectUsdc(item.$1); },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Matches `SendTokenScreen`'s exact Amount box (`64px` height, `#13161B`,
/// `#2A333D`, fitted font size) and `25% / 50% / 75% / 100%` row.
class StellarSendBalanceBar extends StatelessWidget {
  final TextEditingController controller;
  final DepositEvidence? evidence;
  final StellarNetwork network;
  final bool usdc;
  final bool loading;
  final int? selectedPercentage;
  final Color accentColor;
  final VoidCallback onRefresh;
  final void Function(String formattedAmount, int percentage) onSelectPercentage;

  const StellarSendBalanceBar({
    super.key,
    required this.controller,
    required this.evidence,
    required this.network,
    required this.usdc,
    required this.loading,
    this.selectedPercentage,
    this.accentColor = AppColors.accentRed,
    required this.onRefresh,
    required this.onSelectPercentage,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final now = DateTime.now();
    final max = maxSendableStroops(evidence: evidence, network: network, usdc: usdc, now: now);
    final reserves = !usdc && evidence?.account is ActiveStellarAccount
        ? StellarReserves.compute(evidence!.account, evidence?.ledger, now: now)
        : null;
    final unit = usdc ? 'USDC' : 'XLM';
    final availText = loading && max == null
        ? l.balanceSyncingStatus
        : max == null
        ? l.transactionUnavailable
        : stellarAmount(max, l.transactionUnavailable, unit: unit);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('AMOUNT', style: GoogleFonts.inter(color: const Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.7)),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Balance  $availText', style: GoogleFonts.inter(color: const Color(0xFF94A3B8), fontSize: 12)),
                const SizedBox(width: 4),
                InkWell(
                  onTap: loading ? null : onRefresh,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: loading ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.5)) : const Icon(Icons.refresh_rounded, size: 14, color: Color(0xFF94A3B8)),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          height: 64,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: const Color(0xFF13161B),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFF2A333D)),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) => ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, _) {
                final suffixStyle = GoogleFonts.inter(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600);
                final fontSize = fittedAmountFontSize(
                  amountText: value.text,
                  amountStyleFor: (size) => GoogleFonts.inter(fontSize: size, fontWeight: FontWeight.w700),
                  suffixText: unit,
                  suffixStyle: suffixStyle,
                  boxWidth: constraints.maxWidth,
                );
                return Center(
                  child: TextField(
                    controller: controller,
                    textDirection: TextDirection.ltr,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: GoogleFonts.inter(color: Colors.white, fontSize: fontSize, fontWeight: FontWeight.w700),
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      hintText: '0',
                      hintStyle: GoogleFonts.inter(color: const Color(0xFF64748B), fontSize: fontSize, fontWeight: FontWeight.w700),
                      suffixText: unit,
                      suffixStyle: suffixStyle,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (!usdc && reserves != null) ...[
          const SizedBox(height: 8),
          Text(
            '${l.stellarReserve}: ${stellarAmount(reserves.minimum, l.transactionUnavailable)}',
            style: GoogleFonts.inter(color: const Color(0xFF94A3B8), fontSize: 12),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            for (final pct in const [25, 50, 75, 100])
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: pct == 100 ? 0 : 8),
                  child: OutlinedButton(
                    onPressed: max == null || max <= BigInt.zero
                        ? null
                        : () {
                            final amount = percentageSendableStroops(max: max, percentage: pct);
                            if (amount != null) onSelectPercentage(formatEditableStroops(amount), pct);
                          },
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 40),
                      foregroundColor: selectedPercentage == pct ? Colors.white : const Color(0xFF94A3B8),
                      backgroundColor: selectedPercentage == pct ? accentColor : const Color(0xFF13161B),
                      side: BorderSide(color: selectedPercentage == pct ? accentColor : const Color(0xFF2A333D)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: Text('$pct%'),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
