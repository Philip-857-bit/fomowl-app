import '../../../models/stellar/account.dart';
import '../../../models/stellar/network.dart';
import '../../../models/stellar/values.dart';
import '../../../models/token_market_data.dart';
import '../../token_price_service.dart';
import '../assets/stellar_pinned_assets.dart';
import 'stellar_activation.dart';
import 'stellar_receive_service.dart';
import 'stellar_reserves.dart';

class StellarHomeSnapshot {
  final ReceiveTarget target;
  final DepositEvidence? evidence;
  final ActivationState activation;
  final StellarReserves? reserves;
  final BigInt? xlmBalanceStroops;
  final BigInt? usdcBalanceStroops;
  final bool hasUsdcTrustline;
  final bool usdcAuthorized;
  final double? xlmPriceUsd;
  final double? xlmChange24h;
  final double? usdcPriceUsd;
  final double? usdcChange24h;
  final double? totalUsd;
  final bool unavailable;
  final DateTime fetchedAt;

  const StellarHomeSnapshot({
    required this.target,
    required this.evidence,
    required this.activation,
    required this.reserves,
    required this.xlmBalanceStroops,
    required this.usdcBalanceStroops,
    required this.hasUsdcTrustline,
    required this.usdcAuthorized,
    required this.xlmPriceUsd,
    required this.xlmChange24h,
    required this.usdcPriceUsd,
    required this.usdcChange24h,
    required this.totalUsd,
    required this.unavailable,
    required this.fetchedAt,
  });

  double? get xlmValueUsd => _usdOf(xlmBalanceStroops, xlmPriceUsd);
  double? get usdcValueUsd => _usdOf(usdcBalanceStroops, usdcPriceUsd);

  static double? _usdOf(BigInt? stroops, double? priceUsd) {
    if (stroops == null || priceUsd == null || !priceUsd.isFinite) return null;
    if (priceUsd <= 0) return null;
    final units = stroops.toDouble() / 10000000.0;
    final value = units * priceUsd;
    return value.isFinite ? value : null;
  }

  static StellarHomeSnapshot fromEvidence({
    required ReceiveTarget target,
    required DepositEvidence? evidence,
    required Map<String, ({double usd, double? change24h})> quotes,
    required DateTime now,
  }) {
    final account = evidence?.account;
    final activation = activationState(account);
    final reserves = account is ActiveStellarAccount
        ? StellarReserves.compute(account, evidence?.ledger, now: now)
        : null;
    BigInt? xlmBalance;
    BigInt? usdcBalance;
    var hasUsdc = false;
    var usdcAuth = false;
    if (account is ActiveStellarAccount) {
      final nativeMatches = account.balances.where((b) => b.asset is NativeXlm);
      if (nativeMatches.length == 1) {
        xlmBalance = nativeMatches.single.balance;
      }
      final usdcAsset = pinnedUsdc(target.network);
      final usdcMatches = account.balances.where((b) => b.asset == usdcAsset);
      if (usdcMatches.length == 1) {
        hasUsdc = true;
        usdcBalance = usdcMatches.single.balance;
        usdcAuth =
            usdcMatches.single.trustline?.authorization ==
            TrustlineAuthorization.authorized;
      }
    } else if (activation == ActivationState.unactivated) {
      xlmBalance = BigInt.zero;
    }

    final xlmQuote = quotes['stellar'];
    final usdcQuote = quotes['usd-coin'];
    final xlmUsd = _usdOf(xlmBalance, xlmQuote?.usd);
    final usdcUsd = hasUsdc ? _usdOf(usdcBalance, usdcQuote?.usd) : null;
    final totalUsd = (xlmUsd == null && usdcUsd == null)
        ? null
        : (xlmUsd ?? 0.0) + (usdcUsd ?? 0.0);

    return StellarHomeSnapshot(
      target: target,
      evidence: evidence,
      activation: activation,
      reserves: reserves,
      xlmBalanceStroops: xlmBalance,
      usdcBalanceStroops: usdcBalance,
      hasUsdcTrustline: hasUsdc,
      usdcAuthorized: usdcAuth,
      xlmPriceUsd: xlmQuote?.usd,
      xlmChange24h: xlmQuote?.change24h,
      usdcPriceUsd: usdcQuote?.usd,
      usdcChange24h: usdcQuote?.change24h,
      totalUsd: totalUsd,
      unavailable:
          evidence == null || activation == ActivationState.activationUnknown,
      fetchedAt: now,
    );
  }
}

/// Loads admitted Stellar wallet balances for Home without touching legacy
/// chain caches or wallet maps.
class StellarHomeBalanceService {
  final StellarReceiveService _receive = StellarReceiveService();
  final TokenPriceService _prices = TokenPriceService();
  bool _disposed = false;

  Future<StellarHomeSnapshot?> load(String walletAddress) async {
    if (_disposed) return null;
    final targets = await _receive.choices(walletAddress);
    if (_disposed || targets.isEmpty) return null;
    final target = targets.firstWhere(
      (t) => t.network == StellarNetwork.pubnet,
      orElse: () => targets.first,
    );
    return loadTarget(target);
  }

  Future<StellarHomeSnapshot?> loadTarget(ReceiveTarget target) async {
    if (_disposed || !_receive.current(target, target.wallet)) return null;
    final evidenceFuture = _receive.check(target);
    final quotesFuture = _prices
        .getTokenPriceQuotes(const ['stellar', 'usd-coin'])
        .catchError((_) => <String, ({double usd, double? change24h})>{});
    final evidence = await evidenceFuture;
    final quotes = await quotesFuture;
    if (_disposed || !_receive.current(target, target.wallet)) return null;
    return StellarHomeSnapshot.fromEvidence(
      target: target,
      evidence: evidence,
      quotes: quotes,
      now: DateTime.now(),
    );
  }

  Future<List<double>> loadPriceHistory(
    bool isUsdc, {
    String timeframe = '1D',
  }) async {
    if (_disposed) return const [];
    final coinId = isUsdc ? 'usd-coin' : 'stellar';
    try {
      return switch (timeframe) {
        '5M' => await _prices.getPriceHistoryRange(
          coinId,
          window: const Duration(minutes: 5),
        ),
        '1H' => await _prices.getPriceHistoryRange(
          coinId,
          window: const Duration(hours: 1),
        ),
        '1W' => await _prices.getPriceHistory(coinId, days: 7),
        '1M' => await _prices.getPriceHistory(coinId, days: 30),
        '1Y' => await _prices.getPriceHistory(coinId, days: 365),
        _ => await _prices.getPriceHistory(coinId, days: 1),
      };
    } catch (_) {
      return const [];
    }
  }

  Future<TokenMarketData?> loadMarketData(bool isUsdc) async {
    if (_disposed) return null;
    try {
      return await _prices.getTokenMarketData(isUsdc ? 'usd-coin' : 'stellar');
    } catch (_) {
      return null;
    }
  }

  bool isCurrent(ReceiveTarget target, String walletAddress) =>
      !_disposed && _receive.current(target, walletAddress);

  void dispose() {
    _disposed = true;
    _receive.dispose();
  }
}
