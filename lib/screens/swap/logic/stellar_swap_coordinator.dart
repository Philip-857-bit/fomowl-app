import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../constants/app_colors.dart';
import '../../../services/stellar/transfers/stellar_swap_service.dart';
import '../../../services/stellar/transfers/stellar_xdr_signing_service.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../models/chain.dart';
import '../../../models/stellar/network.dart';
import '../../../models/token.dart';
import '../../../services/blockchain_service.dart';
import '../../../services/token_visibility_service.dart';
import '../../../theme/app_chain_theme.dart';
import '../../../utils/toast_utils.dart';
import '../../../utils/token_visibility_utils.dart';
import '../swap_screen_helpers.dart';
import '../widgets/swap_limit_widgets.dart' show NetworkCard, SwapTab;
import '../widgets/swap_network_card.dart';
import 'stellar_swap_adapter.dart';

List<Token> resolveVisibleSwapTokens({
  required List<Token> tokens,
  required BlockchainService blockchain,
  required TokenVisibilityService visibilityService,
  required StellarSwapLaunchContext? stellarContext,
}) {
  if (stellarContext != null) {
    return buildStellarSwapTokens(
      stellarContext.target.network,
      stellarContext.evidence,
    );
  }
  final chainId = blockchain.activeTokenStorageChainId;
  final hiddenTokens = visibilityService.getHiddenTokens(chainId);
  final base = tokens.where((token) {
    if (!isSwapEligibleTokenForChain(token, chainId)) return false;
    if (hiddenTokens.isEmpty) return true;
    final contractAddress = token.contractAddress ?? '';
    if (contractAddress.isEmpty) return true;
    return !TokenVisibilityUtils.contains(hiddenTokens, token);
  }).toList();

  final existing = {
    for (final t in base)
      (t.contractAddress?.trim().toLowerCase() ?? '').isNotEmpty
          ? t.contractAddress!.trim().toLowerCase()
          : t.symbol.toLowerCase(),
  };

  final extra = <Token>[];
  for (final custom in blockchain.customTokensForActiveChain) {
    final addr = custom.address.trim().toLowerCase();
    if (addr.isNotEmpty && existing.contains(addr)) continue;
    final token = Token(
      symbol: custom.symbol,
      name: custom.name,
      contractAddress: custom.address,
      balance: 0,
      valueUsd: 0,
      priceUsd: 0,
      changePercent24h: 0,
      decimals: custom.decimals,
      imageUrl: custom.imageUrl,
      coinGeckoId: custom.coinGeckoId,
      isCertified: false,
      networkKey: custom.networkKey,
      tokenStandard: custom.tokenStandard,
    );
    if (!isSwapEligibleTokenForChain(token, chainId)) continue;
    extra.add(token);
  }
  return extra.isEmpty ? base : [...base, ...extra];
}

Widget buildSwapActiveNetworkCard({
  required BuildContext context,
  required BlockchainService blockchain,
  required StellarSwapLaunchContext? stellarContext,
  required VoidCallback onShowNetworkSelector,
}) {
  if (stellarContext != null) {
    return SwapNetworkCard(
      networkName: stellarContext.target.network == StellarNetwork.testnet
          ? 'Stellar Testnet'
          : 'Stellar',
      accentColor: AppChainTheme.forNetworkKeyInContext(
        context,
        stellarContext.target.network.networkKey,
      ).accentColor,
      logoWidget: SvgPicture.asset(
        'assets/images/chains/stellar.svg',
        width: 22,
        height: 22,
      ),
      canSwitch: false,
    );
  }
  if (blockchain.activeFamily == ChainFamily.evm) {
    return NetworkCard(
      chain: blockchain.activeChain,
      onTap: onShowNetworkSelector,
    );
  }
  return SwapNetworkCard(
    networkName: blockchain.activeNetworkName,
    accentColor: context.chainTheme.accentColor,
    logoUrl: blockchain.activeNetworkLogoUrl,
    canSwitch: blockchain.enabledFamilies.length > 1,
    onChangeNetwork: onShowNetworkSelector,
  );
}

Widget buildSwapHeaderTitle({required SwapTab activeTab}) =>
    activeTab == SwapTab.limit
    ? Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Limit Order',
            style: GoogleFonts.inter(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            'Place a limit order to buy or sell tokens',
            style: GoogleFonts.inter(
              fontSize: 12,
              color: const Color(0xFF8894A0),
            ),
          ),
        ],
      )
    : Text(
        activeTab == SwapTab.bridge ? 'BRIDGE' : 'SWAP',
        style: GoogleFonts.inter(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: Colors.white,
          letterSpacing: 1.8,
        ),
      );

Future<bool> showStellarReviewDialog(
  BuildContext context,
  String title,
  String body,
) async {
  final approved = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogCtx) => AlertDialog(
      backgroundColor: AppColors.cardDark,
      title: Text(title, style: GoogleFonts.inter(color: Colors.white)),
      content: SingleChildScrollView(
        child: SelectableText(
          body,
          style: GoogleFonts.jetBrainsMono(
            fontSize: 11,
            color: Colors.white70,
            height: 1.4,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogCtx, false),
          child: const Text('Reject'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(dialogCtx, true),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF14B6E7),
            foregroundColor: Colors.black,
          ),
          child: const Text('Confirm & Sign'),
        ),
      ],
    ),
  );
  return approved ?? false;
}

/// Runs a same-chain Stellar swap and reports outcome via toast. Returns `true`
/// when a swap was submitted and the caller should clear input and re-quote.
Future<bool> runStellarSwapExecution({
  required BuildContext context,
  required StellarSwapService service,
  required StellarSwapLaunchContext launchContext,
  required StellarSwapQuote quote,
  required String? sellContract,
  required String? buyContract,
  required int slippageBps,
  required void Function(String message) onError,
}) async {
  final result = await service.executeSameChainSwap(
    context: context,
    target: launchContext.target,
    quote: quote,
    sellAsset: parseStellarIssuedId(sellContract),
    buyAsset: parseStellarIssuedId(buyContract),
    slippageBps: slippageBps,
    confirmEnvelope: (_, review) =>
        showStellarReviewDialog(context, 'Review Stellar Swap', review),
    confirmPathPayment: (summary) =>
        showStellarReviewDialog(context, 'Review Stellar SDEX Swap', summary),
  );
  if (!context.mounted || result == null) return false;
  final hash = result.hash;
  final short = hash.length > 10 ? '${hash.substring(0, 10)}...' : hash;
  if (result.status == StellarSubmitStatus.pendingUnknown) {
    ToastUtils.showInfo(
      'Stellar swap status is pending ($short). Check Activity before retrying.',
    );
    return false;
  }
  ToastUtils.showSuccess('Stellar swap submitted ($short)');
  return true;
}
