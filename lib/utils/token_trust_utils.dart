import '../models/token.dart';

enum TokenTrustLevel { verified, unverified, suspicious }

class TokenTrustUtils {
  TokenTrustUtils._();

  static const double minimumUnverifiedWalletValueUsd = 0.25;

  static const Set<String> protectedStablecoinSymbols = {'USDT', 'USDC'};

  static const Map<int, Map<String, Set<String>>> _canonicalContracts = {
    1: {
      'USDC': {'0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48'},
      'USDT': {'0xdac17f958d2ee523a2206206994597c13d831ec7'},
    },
    56: {
      'USDC': {'0x8ac76a51cc950d9822d68b83fe1ad97b32cd580d'},
      'USDT': {'0x55d398326f99059ff775485246999027b3197955'},
    },
    137: {
      'USDC': {'0x3c499c542cef5e3811e1192ce70d8cc03d5c3359'},
      'USDT': {'0xc2132d05d31c914a87c6611c10748aeb04b58e8f'},
    },
    8453: {
      'USDC': {'0x833589fcd6edb6e08f4c7c32d4f71b54bda02913'},
      'USDT': {'0xfde4c96c8593536e31f229ea8f37b2ada2699bb2'},
    },
    42161: {
      'USDC': {'0xaf88d065e77c8cc2239327c5edb3a432268e5831'},
      'USDT': {'0xfd086bc7cd5c481dcc9c85ebe478a1c0b69fcbb9'},
    },
    792703809: {
      'USDC': {'epjfwdd5aufqssqem2qn1xzybapc8g4weggkzwytdt1v'},
      'USDT': {'es9vmfrzacermjfrf4h2fyd4kconky11mcce8benwnyb'},
    },
    728126428: {
      'USDT': {'tr7nhqjekqxgtci8q8zy4pl8otszgjlj6t'},
      'USDC': {'tekxitehnzsmse2xqrbj4w32run966rdz8'},
    },
    -501: {
      'USDC': {'epjfwdd5aufqssqem2qn1xzybapc8g4weggkzwytdt1v'},
      'USDT': {'es9vmfrzacermjfrf4h2fyd4kconky11mcce8benwnyb'},
    },
    -195: {
      'USDT': {'tr7nhqjekqxgtci8q8zy4pl8otszgjlj6t'},
      'USDC': {'tekxitehnzsmse2xqrbj4w32run966rdz8'},
    },
    -148: {
      'USDC': {
        'ga5zsejyb37jrc5avcia5mop4rhtm335x2kgx3ihojapp5re34k4kzvn',
        'usdc:ga5zsejyb37jrc5avcia5mop4rhtm335x2kgx3ihojapp5re34k4kzvn',
        'gbbd47if6lwk7p7mdevscwr7dpuwv3ny3dtqevfl4nat4aqh3zllfla5',
        'usdc:gbbd47if6lwk7p7mdevscwr7dpuwv3ny3dtqevfl4nat4aqh3zllfla5',
      },
      'EURC': {
        'gdhu6wrg4ieqxm5nz4bmpkoxhw76mzm4y2iemfdvxbsdp6sjy4itnpp2',
        'eurc:gdhu6wrg4ieqxm5nz4bmpkoxhw76mzm4y2iemfdvxbsdp6sjy4itnpp2',
        'gb3q6qdzythwt7e5pv3w7fut5gvafc5kszfflpu25go7vtc3nm2ztvo',
        'eurc:gb3q6qdzythwt7e5pv3w7fut5gvafc5kszfflpu25go7vtc3nm2ztvo',
      },
      'PYUSD': {
        'gdqe7ixj4huhv6rqhiuprjseze4drs5wy577o2fy6yq5lvwz7jztu2v5',
        'pyusd:gdqe7ixj4huhv6rqhiuprjseze4drs5wy577o2fy6yq5lvwz7jztu2v5',
        'gbt2kjdkuzyztqpcsr57vzt5njhi4h7fob5lt5fprwsr7i5b4fs3uu7g',
        'pyusd:gbt2kjdkuzyztqpcsr57vzt5njhi4h7fob5lt5fprwsr7i5b4fs3uu7g',
      },
    },
  };

  static TokenTrustLevel levelFor(Token token, {required int chainId}) {
    if (token.contractAddress == null || token.contractAddress!.isEmpty) {
      return TokenTrustLevel.verified;
    }
    if (isCanonicalStablecoin(token, chainId: chainId) ||
        (token.isCertified && token.priceSource.toLowerCase() != 'zerion')) {
      return TokenTrustLevel.verified;
    }
    if (protectedStablecoinSymbols.contains(
      token.symbol.trim().toUpperCase(),
    )) {
      return TokenTrustLevel.suspicious;
    }
    return TokenTrustLevel.unverified;
  }

  static bool isCanonicalStablecoin(Token token, {required int chainId}) {
    final address = token.contractAddress?.trim().toLowerCase();
    if (address == null || address.isEmpty) return false;
    final symbol = token.symbol.trim().toUpperCase();
    return _canonicalContracts[chainId]?[symbol]?.contains(address) ?? false;
  }

  static bool blocksDestination(Token token, {required int chainId}) =>
      levelFor(token, chainId: chainId) == TokenTrustLevel.suspicious;

  static bool showsByDefault(
    Token token, {
    required int chainId,
    bool isUserAdded = false,
  }) {
    if (isUserAdded) return true;
    final trust = levelFor(token, chainId: chainId);
    if (trust == TokenTrustLevel.verified) return true;
    if (trust == TokenTrustLevel.suspicious) return false;
    return token.hasKnownPrice &&
        token.totalValueUsd >= minimumUnverifiedWalletValueUsd;
  }

  static String label(Token token, {required int chainId}) {
    return switch (levelFor(token, chainId: chainId)) {
      TokenTrustLevel.verified => 'Verified',
      TokenTrustLevel.unverified => 'Unverified',
      TokenTrustLevel.suspicious => 'Suspicious stablecoin',
    };
  }

  static String shortenedAddress(String? address) {
    final value = address?.trim() ?? '';
    if (value.length <= 12) return value;
    return '${value.substring(0, 6)}...${value.substring(value.length - 4)}';
  }
}
