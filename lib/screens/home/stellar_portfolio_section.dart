import '../../models/chain.dart';
import '../../models/home/home_portfolio_data.dart';
import '../../models/stellar/network.dart';
import '../../models/token.dart';
import '../../services/stellar/account/stellar_home_balance_service.dart';

/// Builds a proper collapsible [HomePortfolioSection] for Stellar so it sits
/// cleanly alongside EVM, Solana, Tron, and Bitcoin in the Portfolio tab.
List<HomePortfolioSection> mergeStellarPortfolioSection(
  List<HomePortfolioSection> sections, {
  required StellarHomeSnapshot? snapshot,
  required bool enabled,
}) {
  final withoutStellar = sections
      .where(
        (s) => s.chain.chainId != -148 && s.chain.family != ChainFamily.stellar,
      )
      .toList(growable: true);
  if (!enabled || snapshot == null) {
    return withoutStellar;
  }
  final isTestnet = snapshot.target.network == StellarNetwork.testnet;
  final tokens = <Token>[
    Token(
      symbol: 'XLM',
      name: 'Stellar',
      balance: (snapshot.xlmBalanceStroops ?? BigInt.zero).toDouble() / 1e7,
      valueUsd: snapshot.xlmPriceUsd ?? 0.0,
      changePercent24h: snapshot.xlmChange24h ?? 0.0,
      decimals: 7,
      networkKey: snapshot.target.network.networkKey,
      isCertified: true,
    ),
    for (final held in snapshot.issuedAssets)
      Token(
        symbol: held.asset.code,
        name: held.displayName,
        contractAddress: '${held.asset.code}:${held.asset.issuer}',
        balance: held.balanceStroops.toDouble() / 1e7,
        valueUsd: held.priceUsd ?? 0.0,
        changePercent24h: held.change24h ?? 0.0,
        decimals: 7,
        networkKey: snapshot.target.network.networkKey,
        isCertified: held.verified,
      ),
  ];
  withoutStellar.add(
    HomePortfolioSection(
      chain: EvmChain(
        chainId: -148,
        name: isTestnet ? 'Stellar Testnet' : 'Stellar',
        symbol: 'XLM',
        rpcUrl: '',
        family: ChainFamily.stellar,
        logoUrl: 'assets/images/chains/stellar.svg',
      ),
      tokens: tokens,
    ),
  );
  withoutStellar.sort(
    (left, right) => right.totalBalanceUsd.compareTo(left.totalBalanceUsd),
  );
  return withoutStellar;
}
