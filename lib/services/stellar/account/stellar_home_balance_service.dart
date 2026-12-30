import '../../../models/stellar/account.dart';
import '../../../models/stellar/network.dart';
import '../../../models/stellar/values.dart';
import '../../../models/token_market_data.dart';
import '../../token_price_service.dart';
import '../assets/stellar_pinned_assets.dart';
import 'stellar_activation.dart';
import 'stellar_receive_service.dart';
import 'stellar_reserves.dart';

typedef StellarHeldAsset = ({
  IssuedAsset asset,
  String displayName,
  String? coinGeckoId,
  BigInt balanceStroops,
  bool authorized,
  bool verified,
  bool clawbackEnabled,
  double? priceUsd,
  double? change24h,
  double? valueUsd,
});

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
  final List<StellarHeldAsset> issuedAssets;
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
    this.issuedAssets = const [],
    required this.totalUsd,
    required this.unavailable,
    required this.fetchedAt,
  });

  double? get xlmValueUsd => _usdOf(xlmBalanceStroops, xlmPriceUsd);
  double? get usdcValueUsd => _usdOf(usdcBalanceStroops, usdcPriceUsd);

  StellarHeldAsset? findIssued(IssuedAsset asset) {
    for (final item in issuedAssets) {
      if (item.asset == asset) return item;
    }
    return null;
  }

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
    final held = <StellarHeldAsset>[];
    double? total;

    final xlmQuote = quotes['stellar'];
    final usdcQuote = quotes['usd-coin'];

    if (account is ActiveStellarAccount) {
      final nativeMatches = account.balances.where((b) => b.asset is NativeXlm);
      if (nativeMatches.length == 1) {
        xlmBalance = nativeMatches.single.balance;
      }
      final usdcAsset = pinnedUsdc(target.network);
      for (final b in account.balances) {
        final asset = b.asset;
        if (asset is! IssuedAsset) continue;
        final meta = stellarAssetMeta(target.network, asset);
        final quote = meta == null ? null : quotes[meta.coinGeckoId];
        final val = _usdOf(b.balance, quote?.usd);
        final auth =
            b.trustline?.authorization == TrustlineAuthorization.authorized;
        if (asset == usdcAsset) {
          hasUsdc = true;
          usdcBalance = b.balance;
          usdcAuth = auth;
        }
        held.add((
          asset: asset,
          displayName: meta?.displayName ?? asset.code,
          coinGeckoId: meta?.coinGeckoId,
          balanceStroops: b.balance,
          authorized: auth,
          verified: evidence?.assets.isVerified(asset) ?? false,
          clawbackEnabled:
              (meta?.clawbackEnabled ?? false) ||
              (b.trustline?.clawbackEnabled ?? false),
          priceUsd: quote?.usd,
          change24h: quote?.change24h,
          valueUsd: val,
        ));
        if (val != null) total = (total ?? 0.0) + val;
      }
    } else if (activation == ActivationState.unactivated) {
      xlmBalance = BigInt.zero;
    }

    final xlmUsd = _usdOf(xlmBalance, xlmQuote?.usd);
    if (xlmUsd != null) total = (total ?? 0.0) + xlmUsd;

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
      issuedAssets: List<StellarHeldAsset>.unmodifiable(held),
      totalUsd: total,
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

  Future<List<ReceiveTarget>> choices(String walletAddress) async =>
      _disposed ? const [] : _receive.choices(walletAddress);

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
    final quoteIds = <String>{
      'stellar',
      for (final m in curatedStellarAssets(target.network)) m.coinGeckoId,
    }.toList();
    final quotesFuture = _prices
        .getTokenPriceQuotes(quoteIds)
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
    String? coinGeckoId,
    String timeframe = '1D',
  }) async {
    if (_disposed) return const [];
    final coinId = coinGeckoId ?? (isUsdc ? 'usd-coin' : 'stellar');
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

  Future<TokenMarketData?> loadMarketData(
    bool isUsdc, {
    String? coinGeckoId,
  }) async {
    if (_disposed) return null;
    try {
      return await _prices.getTokenMarketData(
        coinGeckoId ?? (isUsdc ? 'usd-coin' : 'stellar'),
      );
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
