import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../constants/app_colors.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/token.dart';
import '../../../../widgets/token_icon.dart';

class TransactionDetailsCard extends StatelessWidget {
  final String fromAddress;
  final String toAddress;
  final String network;
  final Token? token;
  final int? chainId;
  final bool isLoadingGas;
  final bool gasEstimationFailed;
  final String gasLabel;
  final String gasValue;
  final String gasValueUsd;
  final String totalLabel;
  final String maxTotalDisplay;
  final String? speedLabel;
  final String? speedValue;

  const TransactionDetailsCard({
    super.key,
    required this.fromAddress,
    required this.toAddress,
    required this.network,
    this.token,
    required this.chainId,
    required this.isLoadingGas,
    this.gasEstimationFailed = false,
    required this.gasLabel,
    required this.gasValue,
    required this.gasValueUsd,
    required this.totalLabel,
    required this.maxTotalDisplay,
    this.speedLabel,
    this.speedValue,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          _buildDetailRow(l.swapFromLabel, fromAddress),
          _buildDivider(),
          _buildDetailRow(l.swapToLabel, toAddress),
          _buildDivider(),
          _buildNetworkRow(l.network, network),
          if (speedLabel != null && speedValue != null) ...[
            _buildDivider(),
            _buildDetailRow(speedLabel!, speedValue!),
          ],
          _buildDivider(),
          const SizedBox(height: 8),
          isLoadingGas
              ? _buildGasLoading(l)
              : _buildFeeRow(
                  gasLabel,
                  gasValue,
                  gasValueUsd,
                  gasEstimationFailed,
                ),
          const SizedBox(height: 16),
          _buildDivider(),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                totalLabel,
                style: GoogleFonts.outfit(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerEnd,
                    child: Text(
                      maxTotalDisplay,
                      maxLines: 1,
                      textAlign: TextAlign.end,
                      style: GoogleFonts.outfit(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 4,
            child: Text(
              label,
              style: GoogleFonts.outfit(
                fontSize: 14,
                color: Colors.white.withValues(alpha: 0.6),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 5,
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: GoogleFonts.outfit(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNetworkRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 4,
            child: Text(
              label,
              style: GoogleFonts.outfit(
                fontSize: 14,
                color: Colors.white.withValues(alpha: 0.6),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 5,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TokenIcon(
                  tokenSymbol: token?.symbol ?? 'ETH',
                  tokenAddress: token?.contractAddress,
                  tokenImageUrl: token?.imageUrl,
                  size: 18,
                  chainId: chainId,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGasLoading(AppLocalizations l) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              l.networkFeeLabel,
              style: GoogleFonts.outfit(fontSize: 14, color: Colors.white60),
            ),
          ),
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AppColors.accentRed,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            l.loading,
            style: GoogleFonts.outfit(fontSize: 13, color: Colors.white38),
          ),
        ],
      ),
    );
  }

  Widget _buildFeeRow(
    String label,
    String value,
    String usdValue,
    bool isError,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 4,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.outfit(
                    fontSize: 14,
                    color: isError
                        ? AppColors.accentRed
                        : Colors.white.withValues(alpha: 0.6),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  isError ? Icons.warning_amber_rounded : Icons.help_outline,
                  size: 14,
                  color: isError
                      ? AppColors.accentRed
                      : Colors.white.withValues(alpha: 0.3),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 5,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (isError)
                Text(
                  value,
                  softWrap: true,
                  textAlign: TextAlign.end,
                  style: GoogleFonts.outfit(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: AppColors.accentRed,
                  ),
                )
              else
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerEnd,
                  child: Text(
                    value,
                    maxLines: 1,
                    textAlign: TextAlign.end,
                    style: GoogleFonts.outfit(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: Colors.white,
                    ),
                  ),
                ),
              if (!isError && usdValue.isNotEmpty)
                Text(
                  usdValue,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: GoogleFonts.outfit(
                    fontSize: 11,
                    color: Colors.white.withValues(alpha: 0.4),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDivider() =>
      Divider(height: 1, color: Colors.white.withValues(alpha: 0.08));
}
