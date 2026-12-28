import '../../models/chain.dart';
import '../../models/token.dart';
import '../../models/token_standard.dart';
import 'blockchain_catalog.dart';

Token legacyNativeToken(
  List<EvmChain> allChains,
  EvmChain activeChain,
  int chainId,
  String networkKey, {
  double balance = 0.0,
}) {
  final family = NetworkKey.familyOf(networkKey);
  if (family == ChainFamily.solana) {
    return Token(
      symbol: 'SOL',
      name: 'Solana',
      balance: balance,
      valueUsd: 0.0,
      changePercent24h: 0.0,
      decimals: 9,
      imageUrl: BlockchainCatalog.iconUrlForSymbol('SOL'),
      coinGeckoId: 'solana',
      isCertified: true,
      networkKey: networkKey,
      tokenStandard: TokenStandard.native,
    );
  }
  if (family == ChainFamily.tron) {
    return Token(
      symbol: 'TRX',
      name: 'Tron',
      balance: balance,
      valueUsd: 0.0,
      changePercent24h: 0.0,
      decimals: 6,
      imageUrl: BlockchainCatalog.iconUrlForSymbol('TRX'),
      coinGeckoId: 'tron',
      isCertified: true,
      networkKey: networkKey,
      tokenStandard: TokenStandard.native,
    );
  }
  if (family != ChainFamily.evm) {
    throw UnsupportedError('Unsupported legacy token network');
  }
  final chain = allChains.firstWhere(
    (candidate) => candidate.chainId == chainId,
    orElse: () => activeChain,
  );
  return Token(
    symbol: chain.symbol,
    name: chain.name,
    balance: balance,
    valueUsd: 0.0,
    changePercent24h: 0.0,
    decimals: 18,
    imageUrl: chain.logoUrl ?? BlockchainCatalog.iconUrlForSymbol(chain.symbol),
    coinGeckoId: chain.coinGeckoId,
    isCertified: true,
    networkKey: NetworkKey.evm(chain.chainId),
    tokenStandard: TokenStandard.native,
  );
}
