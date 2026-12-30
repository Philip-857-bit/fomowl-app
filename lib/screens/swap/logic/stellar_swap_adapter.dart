import 'dart:async';

import '../../../models/stellar/account.dart';
import '../../../models/stellar/network.dart';
import '../../../models/stellar/values.dart';
import '../../../models/token.dart';
import '../../../services/stellar/account/stellar_receive_service.dart';
import '../../../services/stellar/assets/stellar_pinned_assets.dart';
import '../../../services/stellar/transfers/stellar_payment_input.dart';
import '../../../services/stellar/transfers/stellar_swap_service.dart';
import '../../../services/storage_service.dart';
import '../../../services/swap_service.dart';
import 'non_evm_quote_coordinator.dart';

/// Matches backend `STELLAR_ANALYTICS_CHAIN_ID = -148`. Keeps Stellar isolated
/// from `BlockchainService.activeTokenStorageChainId` (which guards legacy
/// callers with `UnsupportedError`).
const int stellarTokenStorageSentinel = -148;

/// Launch metadata when [SwapScreen] is opened from a Stellar asset detail
/// screen. Contains only public identifiers and balance evidence — never keys.
class StellarSwapLaunchContext {
  const StellarSwapLaunchContext({
    required this.target,
    required this.evidence,
    required this.current,
    this.initialAsset,
  });

  final ReceiveTarget target;
  final DepositEvidence? evidence;
  final bool Function() current;
  final IssuedAsset? initialAsset;
}

/// Builds the token list rendered by `SwapScreen` / `BridgeTabContent` when
/// operating in Stellar mode (native `XLM`, curated `USDC`/`EURC`/`PYUSD`, and
/// any held issued Stellar asset).
List<Token> buildStellarSwapTokens(
  StellarNetwork network,
  DepositEvidence? evidence,
) {
  final account = evidence?.account;
  final active = account is ActiveStellarAccount ? account : null;

  double xlmBalance = 0;
  final heldByAsset = <IssuedAsset, double>{};
  if (active != null) {
    for (final entry in active.balances) {
      final asset = entry.asset;
      if (asset is NativeXlm) {
        xlmBalance = entry.balance.toDouble() / 1e7;
      } else if (asset is IssuedAsset) {
        heldByAsset[asset] = entry.balance.toDouble() / 1e7;
      }
    }
  }

  final tokens = <Token>[
    Token(
      symbol: 'XLM',
      name: 'Stellar',
      contractAddress: null,
      balance: xlmBalance,
      valueUsd: 0,
      changePercent24h: 0,
      decimals: 7,
      networkKey: network.networkKey,
      isCertified: true,
    ),
  ];

  final seen = <IssuedAsset>{};
  for (final meta in curatedStellarAssets(network)) {
    seen.add(meta.asset);
    tokens.add(
      Token(
        symbol: meta.asset.code,
        name: meta.displayName,
        contractAddress: '${meta.asset.code}:${meta.asset.issuer}',
        balance: heldByAsset[meta.asset] ?? 0,
        valueUsd: 0,
        changePercent24h: 0,
        decimals: 7,
        networkKey: network.networkKey,
        isCertified: evidence?.assets.isVerified(meta.asset) ?? true,
      ),
    );
  }

  for (final entry in heldByAsset.entries) {
    if (!seen.add(entry.key)) continue;
    tokens.add(
      Token(
        symbol: entry.key.code,
        name: entry.key.code,
        contractAddress: '${entry.key.code}:${entry.key.issuer}',
        balance: entry.value,
        valueUsd: 0,
        changePercent24h: 0,
        decimals: 7,
        networkKey: network.networkKey,
        isCertified: evidence?.assets.isVerified(entry.key) ?? false,
      ),
    );
  }
  return tokens;
}

/// Fetches a same-chain Soroswap / Horizon SDEX quote and adapts it to the
/// shared [NonEvmQuoteResult] consumed by `SwapScreen`.
Future<NonEvmQuoteResult<StellarSwapQuote>> fetchStellarSwapQuote({
  required StellarSwapService service,
  required Token fromToken,
  required Token toToken,
  required String amountText,
  required String walletAddress,
  required int slippageBps,
  required Duration timeout,
}) async {
  final String amountStroops;
  try {
    amountStroops = paymentUnits(amountText.trim()).toString();
  } on FormatException {
    return const NonEvmQuoteResult.failure('Enter a valid amount.');
  }
  final sellAsset = parseStellarIssuedId(fromToken.contractAddress);
  final buyAsset = parseStellarIssuedId(toToken.contractAddress);
  if (sellAsset == buyAsset) {
    return const NonEvmQuoteResult.failure('Choose two different assets.');
  }

  try {
    final quote = await service
        .quoteSameChainSwap(
          sellAsset: sellAsset,
          buyAsset: buyAsset,
          amountStroops: amountStroops,
          takerAddress: walletAddress,
          slippageBps: slippageBps,
        )
        .timeout(timeout);
    if (quote == null) {
      return const NonEvmQuoteResult.failure(
        'No Stellar swap route found for this pair.',
      );
    }

    final formattedOut = formatStroopsDecimal(quote.amountOut);
    final formattedMinOut = formatStroopsDecimal(quote.minAmountOut);
    final inNum = double.tryParse(formatStroopsDecimal(quote.amountIn)) ?? 0;
    final outNum = double.tryParse(formattedOut) ?? 0;
    final unitRate = inNum > 0 && outNum > 0 ? outNum / inNum : 0.0;

    return NonEvmQuoteResult.success(
      providerQuote: quote,
      swapQuote: SwapQuote(
        amountOutWei: quote.amountOut,
        minAmountOutWei: quote.minAmountOut,
        amountOutFormatted: formattedOut,
        minAmountOutFormatted: formattedMinOut,
        networkFeeUsd: 0,
        networkFeeNative: 0.00001,
        networkFeeUnavailable: false,
        allowanceTarget: '',
        allowanceSpender: null,
        needsAllowance: false,
        hasBalanceIssue: false,
        balanceNeeded: null,
        balanceActual: null,
        platformFeeBps: 0,
        platformFeeUsd: 0,
      ),
      amountOutFormatted: formattedOut,
      unitRate: unitRate,
    );
  } on TimeoutException {
    return const NonEvmQuoteResult.failure('Stellar quote request timed out.');
  } catch (_) {
    return const NonEvmQuoteResult.failure(
      'Unable to fetch Stellar swap quote right now.',
    );
  }
}

/// Resolves the active wallet's public Stellar `G...` address (pubnet first,
/// falling back to testnet). Safe to call from Swap/Bridge; never touches keys.
Future<String?> resolvePublicStellarAddress(
  String? evmWallet, {
  StellarNetwork network = StellarNetwork.pubnet,
}) async {
  final normalized = evmWallet?.trim().toLowerCase() ?? '';
  if (normalized.isEmpty) return null;
  try {
    final store = StorageService().stellarAccounts.publicStore;
    final primary = await store.read(normalized, network);
    if (primary != null) return primary.gAddress;
    final fallbackNetwork = network == StellarNetwork.pubnet
        ? StellarNetwork.testnet
        : StellarNetwork.pubnet;
    final fallback = await store.read(normalized, fallbackNetwork);
    return fallback?.gAddress;
  } catch (_) {
    return null;
  }
}
