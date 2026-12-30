import 'blockchain/legacy_native_token.dart';
import '../models/stellar/network.dart';
import 'stellar/account/stellar_network_selection.dart';
import 'blockchain/bitcoin_catalog.dart';
import 'bitcoin/bitcoin_wallet_vault_service.dart';
import 'bitcoin/bitcoin_wallet_service.dart';
import 'bitcoin/bitcoin_host_availability.dart';
import '../models/bitcoin_account_state.dart';
import 'package:flutter/foundation.dart';
import 'dart:convert';
import 'dart:math';
import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_environment.dart';
import '../models/token.dart';
import '../models/chain.dart';
import '../models/network_entry.dart';
import '../models/token_standard.dart';
import '../models/token_market_data.dart';
import 'blockchain/blockchain_catalog.dart';
import 'blockchain/solana_catalog.dart';
import 'blockchain/tron_catalog.dart';
import 'rpc_service.dart';
import 'token_price_service.dart';
import 'storage_service.dart';
import 'wallet_backend_auth_service.dart';
import 'http_client_service.dart';
import 'blockchain/token_portfolio_module.dart';
import 'home_snapshot_service.dart';
import 'balance_refresh_coordinator.dart';
import 'runtime_config_service.dart';
import 'blockchain/rpc_resilience.dart';
import 'blockchain/evm_decoding.dart';
import 'blockchain/network_address.dart';

/// Blockchain Service — Shared ChangeNotifier Provider
/// Manages active chain, custom chains, and all blockchain interactions.
/// Now delegates core RPC and Price logic to specialized services.
class BlockchainService extends ChangeNotifier {
  final stellarSelection = StellarNetworkSelection();

  // Dependencies
  RpcService? _rpcService;
  TokenPriceService? _priceService;
  final HttpClientService _httpClientService = HttpClientService();
  late final TokenPortfolioModule _tokenPortfolioModule;

  // Configuration Constants
  static const Duration _backendDiscoveryTimeout = Duration(seconds: 25);
  static const Duration _walletTokensCacheTtl = Duration(minutes: 2);
  static const Duration _jitterMax = Duration(milliseconds: 100);
  static const int _circuitBreakerFailureThreshold = 3;

  @visibleForTesting
  static bool shouldApplyLivePriceUpdate({
    required double currentPrice,
    required double nextPrice,
    required double currentChange,
    required double nextChange,
  }) {
    if (!nextPrice.isFinite || nextPrice <= 0) return false;
    if (!currentPrice.isFinite || currentPrice <= 0) return true;

    final priceScale = max(currentPrice.abs(), nextPrice.abs());
    final priceChanged =
        (nextPrice - currentPrice).abs() > priceScale * 0.000001;
    final changeChanged = (nextChange - currentChange).abs() >= 0.0000001;
    return priceChanged || changeChanged;
  }

  static const Duration _circuitBreakerInitialBackoff = Duration(seconds: 30);
  static const Duration _circuitBreakerMaxBackoff = Duration(minutes: 10);
  final StorageService _storageService = StorageService();
  final HomeSnapshotService _homeSnapshotService = HomeSnapshotService();

  final WalletBackendAuthService _walletBackendAuthService =
      WalletBackendAuthService();

  static List<EvmChain> get builtInChains => BlockchainCatalog.builtInChains;

  // Storage keys
  // Base key for custom chains. Per-wallet entries use '$_keyCustomChains:<addr>';
  // the bare key is the legacy device-global entry, migrated on first load.
  static const String _keyCustomChains = 'custom_evm_chains';
  static const String _keyActiveChainId = 'active_chain_id';
  static const String _keyActiveNetworkKey = 'active_network_key';
  static const String _keyCustomTokens = 'custom_tokens_v1';

  // Isolated Stellar view selection — never written to legacy active_network_key.
  StellarNetwork? _activeStellarViewNetwork;
  bool _activeWalletIsStandaloneStellar = false;
  StellarNetwork? get activeStellarViewNetwork => _activeStellarViewNetwork;
  bool get activeWalletIsStandaloneStellar => _activeWalletIsStandaloneStellar;
  String get activeViewNetworkKey =>
      _activeStellarViewNetwork?.networkKey ?? activeNetworkKey;
  String get activeViewNetworkDisplaySymbol =>
      _activeStellarViewNetwork != null ? 'XLM' : activeNetworkDisplaySymbol;
  String? get activeViewNetworkLogoUrl => _activeStellarViewNetwork != null
      ? 'assets/images/chains/stellar.svg'
      : activeNetworkLogoUrl;

  void setActiveStellarViewNetwork(StellarNetwork? network) {
    if (_activeStellarViewNetwork == network) return;
    _activeStellarViewNetwork = network;
    notifyListeners();
  }

  // State
  List<EvmChain> _customChains = [];
  EvmChain _activeChain = builtInChains[0];
  String _activeNetworkKeyOverride = ''; // non-empty for non-EVM families
  // Restore the user's Bitcoin choice only after wallet and runtime admission
  // are known. A temporary startup fallback must not overwrite that choice.
  String? _pendingBitcoinNetworkKey;
  String _pendingBitcoinWalletAddress = '';
  bool _bitcoinAvailable = false;
  bool _bitcoinTestnetEnabled = false;
  Set<ChainFamily> _enabledFamilies = {ChainFamily.evm};
  // Tracks the active wallet's supported chain families. Imported private-key
  // wallets only support a single family (e.g. EVM-only), so the network
  // selector should hide families the wallet cannot use. Defaults to all
  // families until explicitly set so behavior is unchanged at startup.
  Set<ChainFamily> _activeWalletSupportedFamilies = {
    ChainFamily.evm,
    ChainFamily.solana,
    ChainFamily.tron,
  };
  // Lower-cased active wallet address so listeners can detect wallet switches.
  String _activeWalletAddress = '';
  final Map<int, List<CustomTokenDefinition>> _customTokens = {};
  List<Token> _walletTokens = [];
  final Map<String, _WalletTokensCacheEntry> _walletTokensCache = {};
  final Map<String, WalletTokenState> _walletTokenStates = {};
  final Map<String, Future<List<Token>>> _walletTokensInFlight = {};
  final Map<String, int> _bitcoinRefreshEpochs = {};
  final Map<String, DateTime> _backendDiscoveryBackoffUntil = {};
  Timer? _livePriceTimer;
  Timer? _livePriceInitialDelayTimer;
  final Map<String, Set<String>> _trackedPriceIdsByScope = {};
  final Map<String, Duration> _livePriceIntervalsByScope = {};
  Duration _livePriceInterval = const Duration(minutes: 1);
  bool _isLivePriceTicking = false;
  bool _initialized = false;
  Future<void>? _initFuture;

  // Circuit Breaker State
  final Map<String, CircuitBreakerState> _circuitBreakers = {};
  final PerformanceMetrics _metrics = PerformanceMetrics();

  String _lastDiscoverySource = 'unknown';
  bool _lastDiscoveryPartialFailure = false;
  int _lastDiscoveryTokenCount = 0;
  String? _lastDiscoveryMessage;

  late final BitcoinWalletApi _bitcoinWallet;
  BlockchainService({
    BitcoinWalletApi? bitcoinWallet,
    PriceFetcher? priceFetcher,
  }) {
    _bitcoinWallet = bitcoinWallet ?? BitcoinWalletService();
    _tokenPortfolioModule = TokenPortfolioModule(
      getTokenPrices: priceFetcher ?? getTokenPrices,
      getTokenBalance: getTokenBalance,
      resolveIconUrl: BlockchainCatalog.iconUrlForSymbol,
    );
  }

  Duration _getJitter() {
    final random = Random();
    return Duration(
      milliseconds: random.nextInt(_jitterMax.inMilliseconds + 1),
    );
  }

  Duration _calculateBackoffWithJitter(int attemptNumber) {
    final exponent = (attemptNumber - 1).clamp(0, 10);
    final baseBackoff = Duration(seconds: 1 << exponent);
    return baseBackoff + _getJitter();
  }

  // Getters
  List<EvmChain> get allChains => [...builtInChains, ..._customChains];
  List<EvmChain> get customChains => _customChains;
  EvmChain get activeChain => _activeChain;
  String get activeNetworkKey => _activeNetworkKeyOverride.isNotEmpty
      ? _activeNetworkKeyOverride
      : _activeChain.networkKey;
  ChainFamily get activeFamily => NetworkKey.familyOf(activeNetworkKey);
  Set<ChainFamily> get enabledFamilies => Set.unmodifiable(_enabledFamilies);

  SolanaChain get _activeSolanaChain {
    return SolanaCatalog.builtInChains.firstWhere(
      (chain) => chain.networkKey == activeNetworkKey,
      orElse: () => SolanaCatalog.mainnet,
    );
  }

  TronChain get _activeTronChain {
    return TronCatalog.builtInChains.firstWhere(
      (chain) => chain.networkKey == activeNetworkKey,
      orElse: () => TronCatalog.mainnet,
    );
  }

  BitcoinChain get _activeBitcoinChain => BitcoinCatalog.builtInChains
      .firstWhere((chain) => chain.networkKey == activeNetworkKey);

  String get activeNetworkName => switch (activeFamily) {
    ChainFamily.stellar => 'Stellar',
    ChainFamily.bitcoin => _activeBitcoinChain.name,
    ChainFamily.solana => _activeSolanaChain.name,
    ChainFamily.tron => _activeTronChain.name,
    ChainFamily.evm => _activeChain.name,
  };

  String get activeNetworkSymbol => switch (activeFamily) {
    ChainFamily.stellar => 'XLM',
    ChainFamily.bitcoin => _activeBitcoinChain.symbol,
    ChainFamily.solana => _activeSolanaChain.symbol,
    ChainFamily.tron => _activeTronChain.symbol,
    ChainFamily.evm => _activeChain.symbol,
  };

  /// Network identity for selectors/chips. This intentionally differs from
  /// [activeNetworkSymbol] on EVM L2s whose gas token is ETH.
  String get activeNetworkDisplaySymbol => networkIdentitySymbolForKey(
    activeNetworkKey,
    fallback: activeNetworkSymbol,
  );

  String? get activeNetworkCoinGeckoId => switch (activeFamily) {
    ChainFamily.stellar => 'stellar',
    ChainFamily.bitcoin => _activeBitcoinChain.coinGeckoId,
    ChainFamily.solana => _activeSolanaChain.coinGeckoId,
    ChainFamily.tron => _activeTronChain.coinGeckoId,
    ChainFamily.evm => _activeChain.coinGeckoId,
  };

  String? get activeNetworkExplorerUrl => switch (activeFamily) {
    ChainFamily.stellar => null,
    ChainFamily.bitcoin => _activeBitcoinChain.explorerUrl,
    ChainFamily.solana => _activeSolanaChain.explorerUrl,
    ChainFamily.tron => _activeTronChain.explorerUrl,
    ChainFamily.evm => _activeChain.explorerUrl,
  };

  String? get activeNetworkLogoUrl => switch (activeFamily) {
    ChainFamily.stellar => null,
    ChainFamily.bitcoin => _activeBitcoinChain.logoUrl,
    ChainFamily.solana => _activeSolanaChain.logoUrl,
    ChainFamily.tron => _activeTronChain.logoUrl,
    ChainFamily.evm => _activeChain.logoUrl,
  };

  /// Lower-cased address of the wallet currently selected in storage.
  /// Empty until [setActiveWalletContext] runs (e.g. on init or wallet switch).
  String get activeWalletAddress => _activeWalletAddress;

  /// Families the active wallet has actual addresses for. Listeners can use
  /// this to hide selectors that the current wallet cannot service.
  Set<ChainFamily> get activeWalletSupportedFamilies =>
      Set.unmodifiable(_activeWalletSupportedFamilies);

  /// Updates the active-wallet snapshot and notifies listeners. Callers
  /// should invoke this after switching wallets so dependent UI (network
  /// selector, settings, home screen) reacts immediately.
  void setActiveWalletContext({
    required String address,
    required Set<ChainFamily> supportedFamilies,
  }) {
    final trimmedAddress = address.trim();
    final isStandaloneStellar =
        RegExp(r'^G[A-Z2-7]{55}$').hasMatch(trimmedAddress);
    final normalizedAddress = isStandaloneStellar
        ? trimmedAddress
        : trimmedAddress.toLowerCase();
    final normalizedFamilies = isStandaloneStellar
        ? <ChainFamily>{}
        : supportedFamilies.isEmpty
        ? <ChainFamily>{ChainFamily.evm}
        : Set<ChainFamily>.of(supportedFamilies);
    final addressChanged =
        normalizedAddress !=
        (_activeWalletIsStandaloneStellar
            ? _activeWalletAddress
            : _activeWalletAddress.toLowerCase());
    final familiesChanged = !_setEquals(
      normalizedFamilies,
      _activeWalletSupportedFamilies,
    );
    final stellarModeChanged =
        isStandaloneStellar != _activeWalletIsStandaloneStellar;
    if (!addressChanged && !familiesChanged && !stellarModeChanged) {
      return;
    }
    _activeWalletAddress = trimmedAddress;
    _activeWalletSupportedFamilies = normalizedFamilies;
    _activeWalletIsStandaloneStellar = isStandaloneStellar;
    if (isStandaloneStellar) {
      _activeStellarViewNetwork ??= StellarNetwork.pubnet;
    } else if (stellarModeChanged) {
      _activeStellarViewNetwork = null;
    }
    if (_pendingBitcoinNetworkKey != null) {
      if (_pendingBitcoinWalletAddress.isNotEmpty &&
          _pendingBitcoinWalletAddress != normalizedAddress) {
        _clearPendingBitcoinNetwork();
      } else {
        _pendingBitcoinWalletAddress = normalizedAddress;
      }
    }
    // Custom networks are stored per wallet; load this wallet's set on switch.
    if (addressChanged) {
      unawaited(_reloadCustomChainsForActiveWallet());
    }
    final activeNetworkChanged =
        _restorePendingBitcoinNetwork() ||
        _ensureActiveNetworkSupportedByWallet();
    if (activeNetworkChanged) {
      _walletTokens = [];
      unawaited(_saveActiveChain());
      unawaited(_syncNetworkSettingsToBackend());
    }
    notifyListeners();
  }

  /// Runtime/provider availability is supplied by the rollout coordinator.
  void configureBitcoinAvailability({
    required bool available,
    bool testnetEnabled = false,
  }) {
    final nextTestnetEnabled = available && testnetEnabled;
    final needsFallback =
        activeFamily == ChainFamily.bitcoin &&
        !isBitcoinNetworkAvailable(activeNetworkKey);
    if (_bitcoinAvailable == available &&
        _bitcoinTestnetEnabled == nextTestnetEnabled &&
        !needsFallback) {
      return;
    }
    _bitcoinAvailable = available;
    BitcoinHostAvailability.configure(mainnet: available);
    _bitcoinTestnetEnabled = nextTestnetEnabled;
    _restorePendingBitcoinNetwork();
    if (activeFamily == ChainFamily.bitcoin &&
        !isBitcoinNetworkAvailable(activeNetworkKey)) {
      _ensureActiveNetworkSupportedByWallet();
      unawaited(BitcoinWalletVaultService.invalidateOpenAccounts());
    }
    notifyListeners();
  }

  void _clearPendingBitcoinNetwork() {
    _pendingBitcoinNetworkKey = null;
    _pendingBitcoinWalletAddress = '';
  }

  bool _restorePendingBitcoinNetwork() {
    final key = _pendingBitcoinNetworkKey;
    if (key == null ||
        _activeWalletAddress.isEmpty ||
        !_enabledFamilies.contains(ChainFamily.bitcoin) ||
        !_activeWalletSupportedFamilies.contains(ChainFamily.bitcoin) ||
        !isBitcoinNetworkAvailable(key)) {
      return false;
    }
    _activeNetworkKeyOverride = key;
    _walletTokens = [];
    _clearPendingBitcoinNetwork();
    return true;
  }

  bool isBitcoinNetworkAvailable(String key) =>
      _bitcoinAvailable &&
      (key == 'bitcoin:mainnet' ||
          key == 'bitcoin:testnet4' && _bitcoinTestnetEnabled);
  bool _familyAvailable(ChainFamily family) =>
      family != ChainFamily.stellar &&
      (family != ChainFamily.bitcoin || _bitcoinAvailable);

  bool _ensureActiveNetworkSupportedByWallet() {
    if (_activeWalletSupportedFamilies.contains(activeFamily) &&
        (activeFamily != ChainFamily.bitcoin ||
            isBitcoinNetworkAvailable(activeNetworkKey))) {
      return false;
    }
    final fallbackFamily = _fallbackFamilyForActiveWallet();
    if (fallbackFamily == null) {
      return false;
    }
    return _activateDefaultNetworkForFamily(fallbackFamily);
  }

  ChainFamily? _fallbackFamilyForActiveWallet() {
    const preferredOrder = [
      ChainFamily.evm,
      ChainFamily.solana,
      ChainFamily.tron,
      ChainFamily.bitcoin,
    ];
    for (final family in preferredOrder) {
      if (_activeWalletSupportedFamilies.contains(family) &&
          _familyAvailable(family) &&
          _enabledFamilies.contains(family)) {
        return family;
      }
    }
    for (final family in preferredOrder) {
      if (_activeWalletSupportedFamilies.contains(family) &&
          _familyAvailable(family)) {
        _enabledFamilies.add(family);
        unawaited(_storageService.setEnabledChainFamilies(_enabledFamilies));
        return family;
      }
    }
    return null;
  }

  bool _activateDefaultNetworkForFamily(ChainFamily family) {
    final before = activeNetworkKey;
    switch (family) {
      case ChainFamily.stellar:
        return false;
      case ChainFamily.bitcoin:
        if (!_bitcoinAvailable) return false;
        _activeNetworkKeyOverride = NetworkKey.bitcoin('mainnet');
        break;
      case ChainFamily.evm:
        _activeNetworkKeyOverride = '';
        break;
      case ChainFamily.solana:
        _activeNetworkKeyOverride = NetworkKey.solana('mainnet-beta');
        break;
      case ChainFamily.tron:
        _activeNetworkKeyOverride = NetworkKey.tron('mainnet');
        break;
    }
    return activeNetworkKey != before;
  }

  bool _setEquals<T>(Set<T> a, Set<T> b) {
    if (a.length != b.length) return false;
    for (final item in a) {
      if (!b.contains(item)) return false;
    }
    return true;
  }

  /// Effective family filter for the network selector: only entries that are
  /// both globally enabled AND supported by the active wallet are shown.
  Set<ChainFamily> get _selectorFamilies => {
    for (final family in _enabledFamilies)
      if (_activeWalletSupportedFamilies.contains(family) &&
          _familyAvailable(family))
        family,
  };

  /// Ordered network entries for the selector, filtered by enabled families.
  /// Order: ETH(1), BNB(56), Base(8453), Solana, Tron, Polygon(137),
  ///        Arbitrum(42161), Optimism(10), then any other enabled EVM chains.
  List<NetworkEntry> get networkEntries {
    if (_activeWalletIsStandaloneStellar) return const [];
    const priorityChainIds = [1, 56, 8453, 137, 42161, 10];
    final entries = <NetworkEntry>[];
    final selectorFamilies = _selectorFamilies;

    if (selectorFamilies.contains(ChainFamily.evm)) {
      // Priority EVM chains first, in defined order.
      for (final id in priorityChainIds) {
        final chain = allChains.firstWhere(
          (c) => c.chainId == id,
          orElse: () => EvmChain(name: '', symbol: '', chainId: -1, rpcUrl: ''),
        );
        if (chain.chainId != -1) entries.add(EvmNetworkEntry(chain));
      }
      // Solana and Tron slots appear after Base (index 2) in the fixed order.
      // We insert them after Base by post-processing below.
    }

    if (selectorFamilies.contains(ChainFamily.solana)) {
      entries.add(SolanaNetworkEntry(SolanaCatalog.mainnet));
    }

    if (selectorFamilies.contains(ChainFamily.tron)) {
      entries.add(TronNetworkEntry(TronCatalog.mainnet));
    }
    if (selectorFamilies.contains(ChainFamily.bitcoin)) {
      entries.add(BitcoinNetworkEntry(BitcoinCatalog.mainnet));
      if (_bitcoinTestnetEnabled) {
        entries.add(BitcoinNetworkEntry(BitcoinCatalog.testnet4));
      }
    }

    if (selectorFamilies.contains(ChainFamily.evm)) {
      // Remaining enabled EVM chains not in priority list.
      for (final chain in allChains) {
        if (!priorityChainIds.contains(chain.chainId)) {
          entries.add(EvmNetworkEntry(chain));
        }
      }
    }

    // Re-order: ensure Solana and Tron appear after Base(8453).
    final solanaIdx = entries.indexWhere((e) => e is SolanaNetworkEntry);
    final baseIdx = entries.indexWhere(
      (e) => e is EvmNetworkEntry && e.chain.chainId == 8453,
    );

    NetworkEntry? solanaEntry;
    NetworkEntry? tronEntry;
    if (solanaIdx != -1) {
      solanaEntry = entries.removeAt(solanaIdx);
    }
    final newTronIdx = entries.indexWhere((e) => e is TronNetworkEntry);
    if (newTronIdx != -1) {
      tronEntry = entries.removeAt(newTronIdx);
    }

    var insertAt = baseIdx != -1 ? baseIdx + 1 : entries.length;
    if (tronEntry != null) {
      entries.insert(insertAt, tronEntry);
    }
    if (solanaEntry != null) {
      entries.insert(insertAt, solanaEntry);
    }

    return entries;
  }

  /// Returns the chain-ID key used to bucket custom token definitions.
  /// Mirrors the sentinel logic in TokenManagementScreen and TokenVisibilityService:
  /// EVM uses the real chainId; Solana = -501; Tron = -195.
  int get _customTokenChainKey {
    return _customTokenChainKeyForNetwork(
      activeNetworkKey,
      _activeChain.chainId,
    );
  }

  int get activeTokenStorageChainId => _customTokenChainKey;

  int _customTokenChainKeyForNetwork(
    String networkKey,
    int evmFallbackChainId,
  ) {
    switch (NetworkKey.familyOf(networkKey)) {
      case ChainFamily.stellar:
        throw UnsupportedError('Use the Stellar wallet flow');
      case ChainFamily.bitcoin:
        return BitcoinLegacyUiIds.forNetworkKey(networkKey);
      case ChainFamily.solana:
        return -501;
      case ChainFamily.tron:
        return -195;
      case ChainFamily.evm:
        return NetworkKey.evmChainIdOf(networkKey) ?? evmFallbackChainId;
    }
  }

  List<CustomTokenDefinition> get customTokensForActiveChain =>
      activeFamily == ChainFamily.bitcoin
      ? const []
      : List.unmodifiable(
          (_customTokens[_customTokenChainKey] ?? const []).where(
            _customTokenMatchesActiveNetwork,
          ),
        );

  List<CustomTokenDefinition> customTokensForChain(int chainId) =>
      List.unmodifiable(_customTokens[chainId] ?? const []);

  String get lastDiscoverySource => _lastDiscoverySource;
  bool get lastDiscoveryPartialFailure => _lastDiscoveryPartialFailure;
  int get lastDiscoveryTokenCount => _lastDiscoveryTokenCount;
  String? get lastDiscoveryMessage => _lastDiscoveryMessage;

  /// Get performance metrics for observability (for logging/debugging)
  Map<String, dynamic> get performanceMetrics => _metrics.toJson();

  @visibleForTesting
  static List<Token> ensureNativeTokenPresent(
    List<Token> tokens, {
    required Token nativeToken,
  }) {
    final hasNative = tokens.any(
      (token) =>
          (token.contractAddress == null ||
              token.contractAddress!.trim().isEmpty) ||
          token.effectiveTokenStandard == TokenStandard.native,
    );
    if (hasNative) return tokens;
    return [nativeToken, ...tokens];
  }

  List<Token> get tokens {
    final scopedTokens = _walletTokens
        .where(_tokenMatchesActiveNetwork)
        .toList(growable: false);
    if (scopedTokens.isNotEmpty) {
      return ensureNativeTokenPresent(
        scopedTokens,
        nativeToken: activeNativeToken,
      );
    }
    return [activeNativeToken];
  }

  bool _tokenMatchesActiveNetwork(Token token) {
    return _tokenMatchesNetwork(token, activeNetworkKey);
  }

  bool _tokenMatchesNetwork(Token token, String networkKey) {
    final expectedKey = networkKey.trim().toLowerCase();
    if (expectedKey.isEmpty) {
      return true;
    }
    final expectedFamily = NetworkKey.familyOf(expectedKey);
    final tokenKey = token.networkKey?.trim().toLowerCase();
    if (tokenKey != null && tokenKey.isNotEmpty) {
      return tokenKey == expectedKey;
    }

    // Legacy EVM tokens were stored before networkKey existed.
    if (expectedFamily == ChainFamily.evm) {
      return true;
    }

    // Permit a legacy native placeholder only when it is clearly the active
    // network's native asset; this avoids ETH/BNB leaking into Solana/Tron.
    final contract = token.contractAddress?.trim();
    return (contract == null || contract.isEmpty) &&
        token.symbol.trim().toLowerCase() ==
            activeNetworkSymbol.trim().toLowerCase();
  }

  bool _tokenAddressLooksForeignForActiveNetwork(String? contractAddress) {
    return _tokenAddressLooksForeignForNetwork(
      contractAddress,
      activeNetworkKey,
    );
  }

  bool _tokenAddressLooksForeignForNetwork(
    String? contractAddress,
    String networkKey,
  ) {
    final address = contractAddress?.trim();
    if (address == null || address.isEmpty) {
      return false;
    }
    switch (NetworkKey.familyOf(networkKey)) {
      case ChainFamily.bitcoin || ChainFamily.stellar:
        return true;
      case ChainFamily.evm:
        return !RegExp(r'^0x[a-fA-F0-9]{40}$').hasMatch(address);
      case ChainFamily.solana:
      case ChainFamily.tron:
        return address.startsWith(RegExp(r'0x', caseSensitive: false));
    }
  }

  TokenStandard _defaultTokenStandardForActiveNetwork({
    required bool isNative,
  }) {
    if (isNative) return TokenStandard.native;
    return switch (activeFamily) {
      ChainFamily.bitcoin || ChainFamily.stellar => throw UnsupportedError(
        'This network is unavailable for this operation.',
      ),
      ChainFamily.solana => TokenStandard.spl,
      ChainFamily.tron => TokenStandard.trc20,
      ChainFamily.evm => TokenStandard.erc20,
    };
  }

  bool _customTokenMatchesActiveNetwork(CustomTokenDefinition token) {
    final tokenNetworkKey = token.networkKey?.trim().toLowerCase();
    if (tokenNetworkKey != null &&
        tokenNetworkKey.isNotEmpty &&
        tokenNetworkKey != activeNetworkKey.toLowerCase()) {
      return false;
    }
    return !_tokenAddressLooksForeignForActiveNetwork(token.address);
  }

  Token get activeNativeToken {
    return Token(
      symbol: activeNetworkSymbol,
      name: activeNetworkName,
      balance: 0.0,
      valueUsd: 0.0,
      changePercent24h: 0.0,
      decimals: switch (activeFamily) {
        ChainFamily.stellar => 7,
        ChainFamily.bitcoin => 8,
        ChainFamily.solana => 9,
        ChainFamily.tron => 6,
        ChainFamily.evm => 18,
      },
      imageUrl:
          activeNetworkLogoUrl ??
          BlockchainCatalog.iconUrlForSymbol(activeNetworkSymbol),
      coinGeckoId: activeNetworkCoinGeckoId,
      isCertified: true,
      networkKey: activeNetworkKey,
      tokenStandard: TokenStandard.native,
    );
  }

  WalletTokenState getWalletTokenState(String walletAddress, {int? chainId}) {
    final effectiveChainId = _walletTokenChainIdForRequest(chainId);
    final cacheKey = _walletTokenCacheKeyForRequest(walletAddress, chainId);
    return _walletTokenStates[cacheKey] ??
        WalletTokenState(
          tokens: getCachedWalletTokens(
            walletAddress,
            chainId: effectiveChainId,
          ),
          source: 'none',
          isLoading: false,
          isStale: false,
        );
  }

  List<Token> getCachedWalletTokens(String walletAddress, {int? chainId}) {
    final cacheKey = _walletTokenCacheKeyForRequest(walletAddress, chainId);
    final now = DateTime.now();
    final state = _walletTokenStates[cacheKey];
    final stateLastUpdatedAt = state?.lastUpdatedAt;
    if (state != null &&
        state.tokens.isNotEmpty &&
        stateLastUpdatedAt != null &&
        now.difference(stateLastUpdatedAt) < _walletTokensCacheTtl) {
      return List<Token>.from(state.tokens);
    }
    final cached = _walletTokensCache[cacheKey];
    if (cached != null &&
        cached.tokens.isNotEmpty &&
        now.difference(cached.fetchedAt) < _walletTokensCacheTtl) {
      return List<Token>.from(cached.tokens);
    }
    return const [];
  }

  int _walletTokenChainIdForRequest(int? chainId) {
    if (_isActiveNonEvmTokenRequest(chainId)) {
      return activeTokenStorageChainId;
    }
    return chainId ?? _activeChain.chainId;
  }

  String _walletTokenCacheKeyForRequest(String walletAddress, int? chainId) {
    if (chainId == BitcoinLegacyUiIds.mainnet ||
        chainId == BitcoinLegacyUiIds.testnet4) {
      return _walletTokenStateKeyForNetwork(
        BitcoinLegacyUiIds.networkKey(chainId!),
        walletAddress,
      );
    }
    if (_isActiveNonEvmTokenRequest(chainId)) {
      return _walletTokenStateKeyForNetwork(activeNetworkKey, walletAddress);
    }
    return _walletTokenStateKey(chainId ?? _activeChain.chainId, walletAddress);
  }

  bool _isActiveNonEvmTokenRequest(int? chainId) {
    return activeFamily != ChainFamily.evm &&
        (chainId == null || chainId == activeTokenStorageChainId);
  }

  String _walletTokenStateKey(int chainId, String walletAddress) =>
      '$chainId:${walletAddress.toLowerCase()}';

  /// For non-EVM families the chainId is meaningless; use the networkKey instead.
  String _walletTokenStateKeyForNetwork(
    String networkKey,
    String walletAddress,
  ) => '$networkKey:${walletAddress.toLowerCase()}';

  void _setWalletTokenState(
    String cacheKey,
    WalletTokenState state, {
    required int chainId,
    bool notify = false,
  }) {
    _walletTokenStates[cacheKey] = state;
    if (activeTokenStorageChainId == chainId) {
      _walletTokens = List<Token>.from(state.tokens);
    }
    if (notify) {
      notifyListeners();
    }
  }

  Future<void> _syncHomeSnapshotForWallet(
    String walletAddress,
    int chainId,
    List<Token> tokens,
  ) async {
    final existing = await _homeSnapshotService.loadSnapshot(
      chainId,
      walletAddress,
    );
    if (existing == null) {
      return;
    }
    final totalBalance = tokens.fold<double>(
      0,
      (sum, token) => sum + token.totalValueUsd,
    );
    await _homeSnapshotService.saveSnapshot(
      HomePortfolioSnapshot(
        walletAddress: existing.walletAddress,
        chainId: existing.chainId,
        walletName: existing.walletName,
        totalBalance: totalBalance,
        tokens: tokens,
        timestamp: DateTime.now(),
      ),
    );
  }

  /// Update dependencies from ProxyProvider
  void updateDependencies(RpcService rpc, TokenPriceService price) {
    _rpcService = rpc;
    _priceService = price;
    notifyListeners();
  }

  /// Initialize — load persisted chains and active chain from storage
  Future<void> init() async {
    if (_initialized) {
      debugPrint('[OWLLET] BlockchainService: Already initialized.');
      return;
    }

    final existingInit = _initFuture;
    if (existingInit != null) {
      await existingInit;
      return;
    }

    final future = _runInit();
    _initFuture = future;
    try {
      await future;
    } finally {
      if (identical(_initFuture, future)) {
        _initFuture = null;
      }
    }
  }

  Future<void> _runInit() async {
    debugPrint('[OWLLET] BlockchainService: Starting initialization...');
    try {
      debugPrint('[OWLLET] BlockchainService: Loading custom chains...');
      await _loadCustomChains();

      debugPrint('[OWLLET] BlockchainService: Loading active chain...');
      await _loadActiveChain();

      debugPrint('[OWLLET] BlockchainService: Loading custom tokens...');
      await _loadCustomTokens();

      _initialized = true;
      debugPrint('[OWLLET] BlockchainService: Local init SUCCESS.');
      notifyListeners();

      // Do not block first paint on a best-effort backend settings fetch.
      unawaited(_hydrateNetworkSettingsAfterInit());
    } catch (e) {
      debugPrint('[OWLLET] BlockchainService: Init FAILED with error: $e');
      _initialized = false;
      notifyListeners();
    }
  }

  Future<void> _hydrateNetworkSettingsAfterInit() async {
    debugPrint('[OWLLET] BlockchainService: Hydrating from backend...');
    final beforeChainId = _activeChain.chainId;
    final beforeCustomCount = _customChains.length;
    await _hydrateNetworkSettingsFromBackend();
    if (beforeChainId != _activeChain.chainId ||
        beforeCustomCount != _customChains.length) {
      debugPrint(
        '[OWLLET] BlockchainService: Backend hydration updated chains.',
      );
      notifyListeners();
    }
  }

  void refresh() {
    _walletTokens = [];
    notifyListeners();
  }

  // ─── CHAIN MANAGEMENT ───────────────────────────

  /// SharedPreferences key for the active wallet's custom chains. Custom
  /// networks are isolated per wallet so one wallet's networks don't leak into
  /// another on a shared device. When no wallet is active yet, the legacy
  /// device-global key is used.
  String _customChainsStorageKey() {
    final addr = _activeWalletAddress.trim().toLowerCase();
    return addr.isEmpty ? _keyCustomChains : '$_keyCustomChains:$addr';
  }

  Future<void> _loadCustomChains() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = _customChainsStorageKey();
      var jsonStr = prefs.getString(key);

      // One-time migration: the custom-chain list used to be device-global.
      // The first wallet that loads adopts any legacy list, then the global
      // entry is removed so other wallets correctly start empty.
      if (jsonStr == null && key != _keyCustomChains) {
        final legacy = prefs.getString(_keyCustomChains);
        if (legacy != null &&
            legacy.trim().isNotEmpty &&
            legacy.trim() != '[]') {
          jsonStr = legacy;
          await prefs.setString(key, legacy);
          await prefs.remove(_keyCustomChains);
        }
      }

      if (jsonStr != null) {
        final list = jsonDecode(jsonStr) as List;
        _customChains = list
            .whereType<Map<String, dynamic>>()
            .where(EvmChain.isEvmEntry)
            .map(EvmChain.fromJson)
            .map(_normalizeCustomChain)
            .toList();
      } else {
        // No entry for this wallet — ensure a previous wallet's chains don't
        // linger after a switch.
        _customChains = [];
      }
    } catch (e) {
      debugPrint('Error loading custom chains: $e');
    }
  }

  Future<void> _saveCustomChains() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = jsonEncode(_customChains.map((c) => c.toJson()).toList());
      await prefs.setString(_customChainsStorageKey(), jsonStr);
    } catch (e) {
      debugPrint('Error saving custom chains: $e');
    }
  }

  /// Reload custom chains for the now-active wallet (called on wallet switch)
  /// and fall back to a built-in network if the active chain belonged to the
  /// previous wallet's custom set.
  Future<void> _reloadCustomChainsForActiveWallet() async {
    await _loadCustomChains();
    final activeStillValid = allChains.any(
      (c) => c.chainId == _activeChain.chainId,
    );
    if (!activeStillValid) {
      _activeChain = builtInChains[0];
      await _saveActiveChain();
    }
    notifyListeners();
  }

  Future<void> _loadActiveChain() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final networkKey = prefs.getString(_keyActiveNetworkKey);
      final family = NetworkKey.tryFamilyOf(networkKey);
      // Load preference before deciding whether a saved Bitcoin choice is valid.
      final saved = await _storageService.getEnabledChainFamilies();
      _enabledFamilies = saved ?? {ChainFamily.evm};
      if (family == null || family == ChainFamily.stellar) return;
      if (family == ChainFamily.bitcoin) {
        _activeNetworkKeyOverride = '';
        if ((networkKey == 'bitcoin:mainnet' ||
                networkKey == 'bitcoin:testnet4') &&
            _enabledFamilies.contains(ChainFamily.bitcoin)) {
          _pendingBitcoinNetworkKey = networkKey;
          _pendingBitcoinWalletAddress = _activeWalletAddress.toLowerCase();
          _restorePendingBitcoinNetwork();
        }
      } else if (family == ChainFamily.solana || family == ChainFamily.tron) {
        _activeNetworkKeyOverride = networkKey!;
      } else {
        _activeNetworkKeyOverride = '';
        final chainId =
            NetworkKey.evmChainIdOf(networkKey) ??
            prefs.getInt(_keyActiveChainId);
        if (chainId != null) {
          _activeChain = allChains.firstWhere(
            (c) => c.chainId == chainId,
            orElse: () => builtInChains[0],
          );
        }
      }

      // Load enabled families; default to evm-only for existing users.
      // A stale saved active network must not restore a disabled Bitcoin preference.
      if (activeFamily == ChainFamily.bitcoin &&
          !_enabledFamilies.contains(ChainFamily.bitcoin)) {
        final fallback = _fallbackFamilyForActiveWallet();
        if (fallback != null) {
          _activateDefaultNetworkForFamily(fallback);
          await _saveActiveChain();
        }
      } else if (_pendingBitcoinNetworkKey == null) {
        _enabledFamilies.add(NetworkKey.familyOf(activeNetworkKey));
      }
    } catch (e) {
      debugPrint('Error loading active chain: $e');
    }
  }

  Future<void> _saveActiveChain() async {
    if (_pendingBitcoinNetworkKey != null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_activeNetworkKeyOverride.isNotEmpty) {
        await prefs.setString(_keyActiveNetworkKey, _activeNetworkKeyOverride);
      } else {
        await prefs.setInt(_keyActiveChainId, _activeChain.chainId);
        await prefs.setString(_keyActiveNetworkKey, _activeChain.networkKey);
      }
    } catch (e) {
      debugPrint('Error saving active chain: $e');
    }
  }

  @visibleForTesting
  Future<void> loadActiveNetworkForTest() => _loadActiveChain();

  @visibleForTesting
  Future<void> saveActiveNetworkForTest() => _saveActiveChain();

  void setActiveChain(EvmChain chain) {
    _activeStellarViewNetwork = null;
    _clearPendingBitcoinNetwork();
    _activeNetworkKeyOverride = '';
    _activeChain = chain;
    refresh();
    _saveActiveChain();
    unawaited(_syncNetworkSettingsToBackend());
  }

  void setActiveChainByChainId(int chainId) {
    _activeStellarViewNetwork = null;
    _clearPendingBitcoinNetwork();
    _activeNetworkKeyOverride = '';
    _activeChain = allChains.firstWhere(
      (c) => c.chainId == chainId,
      orElse: () => builtInChains[0],
    );
    refresh();
    _saveActiveChain();
    unawaited(_syncNetworkSettingsToBackend());
  }

  void setActiveNetworkKey(String networkKey) {
    final family = NetworkKey.tryFamilyOf(networkKey);
    if (family == null || family == ChainFamily.stellar) return;
    _activeStellarViewNetwork = null;
    if (family == ChainFamily.bitcoin) {
      if (!isBitcoinNetworkAvailable(networkKey) ||
          !_activeWalletSupportedFamilies.contains(ChainFamily.bitcoin)) {
        return;
      }
      unawaited(BitcoinWalletVaultService.invalidateOpenAccounts());
      _clearPendingBitcoinNetwork();
      _activeNetworkKeyOverride = networkKey;
      refresh();
      unawaited(_saveActiveChain());
      return;
    }
    if (activeFamily == ChainFamily.bitcoin) {
      unawaited(BitcoinWalletVaultService.invalidateOpenAccounts());
    }
    if (_activeWalletAddress.isNotEmpty &&
        !_activeWalletSupportedFamilies.contains(family)) {
      final fallbackFamily = _fallbackFamilyForActiveWallet();
      if (fallbackFamily != null &&
          _activateDefaultNetworkForFamily(fallbackFamily)) {
        refresh();
        _saveActiveChain();
        unawaited(_syncNetworkSettingsToBackend());
      }
      return;
    }
    _clearPendingBitcoinNetwork();
    if (family == ChainFamily.solana || family == ChainFamily.tron) {
      _activeNetworkKeyOverride = family == ChainFamily.tron
          ? NetworkKey.tron('mainnet')
          : networkKey;
      refresh();
      _saveActiveChain();
      return;
    }
    _activeNetworkKeyOverride = '';
    final chainId = NetworkKey.evmChainIdOf(networkKey);
    if (chainId != null) {
      setActiveChainByChainId(chainId);
    }
  }

  /// Resolves a mini-app requested network against the networks currently
  /// available to this wallet. Unknown, disabled, and unsupported networks are
  /// rejected instead of falling through to the default Ethereum chain.
  NetworkEntry? availableNetworkEntryForKey(String networkKey) {
    final normalized = networkKey.trim().toLowerCase();
    final canonical = normalized == 'solana:mainnet-beta'
        ? NetworkKey.solana('mainnet-beta')
        : normalized;
    for (final entry in networkEntries) {
      if (entry.networkKey.toLowerCase() == canonical) {
        return entry;
      }
    }
    return null;
  }

  /// Safely switches to an available network and verifies the postcondition.
  bool trySetActiveNetworkKey(String networkKey) {
    final entry = availableNetworkEntryForKey(networkKey);
    if (entry == null) {
      return false;
    }
    setActiveNetworkKey(entry.networkKey);
    return activeNetworkKey == entry.networkKey;
  }

  Future<void> setEnabledFamilies(Set<ChainFamily> families) async {
    final legacy = families.difference({ChainFamily.stellar});
    if (legacy.isEmpty) return;
    _enabledFamilies = legacy;
    if (!_enabledFamilies.contains(ChainFamily.bitcoin) &&
        _pendingBitcoinNetworkKey != null) {
      _clearPendingBitcoinNetwork();
      await _saveActiveChain();
    }
    _restorePendingBitcoinNetwork();
    // If current active family is no longer enabled, switch to first available.
    if (!_enabledFamilies.contains(activeFamily)) {
      final firstFamily = _enabledFamilies.first;
      final defaultKey = switch (firstFamily) {
        ChainFamily.stellar => NetworkKey.stellar('pubnet'),
        ChainFamily.bitcoin => NetworkKey.bitcoin('mainnet'),
        ChainFamily.solana => NetworkKey.solana('mainnet-beta'),
        ChainFamily.tron => NetworkKey.tron('mainnet'),
        ChainFamily.evm => NetworkKey.evm(builtInChains[0].chainId),
      };
      setActiveNetworkKey(defaultKey);
    }
    await _storageService.setEnabledChainFamilies(_enabledFamilies);
    notifyListeners();
  }

  Future<bool> addCustomChain(EvmChain chain) async {
    if (allChains.any((c) => c.chainId == chain.chainId)) return false;
    _customChains.add(_normalizeCustomChain(chain));
    await _saveCustomChains();
    unawaited(_syncNetworkSettingsToBackend());
    notifyListeners();
    return true;
  }

  /// Update an existing custom chain identified by [originalChainId].
  /// Returns false if the new chain id collides with a different existing
  /// chain (built-in or custom). Keeps the edited network active if it was.
  Future<bool> updateCustomChain(int originalChainId, EvmChain updated) async {
    final index = _customChains.indexWhere((c) => c.chainId == originalChainId);
    if (index < 0) return false;
    // A changed chain id must not collide with any OTHER chain.
    if (updated.chainId != originalChainId &&
        allChains.any((c) => c.chainId == updated.chainId)) {
      return false;
    }
    final normalized = _normalizeCustomChain(updated);
    _customChains[index] = normalized;
    if (_activeChain.chainId == originalChainId) {
      _activeChain = normalized;
      await _saveActiveChain();
    }
    await _saveCustomChains();
    unawaited(_syncNetworkSettingsToBackend());
    notifyListeners();
    return true;
  }

  Future<void> removeCustomChain(int chainId) async {
    _customChains.removeWhere((c) => c.chainId == chainId);
    if (_activeChain.chainId == chainId) {
      _activeChain = builtInChains[0];
      await _saveActiveChain();
    }
    await _saveCustomChains();
    unawaited(_syncNetworkSettingsToBackend());
    notifyListeners();
  }

  // ─── RPC DELEGATION ─────────────────────────────

  Future<dynamic> _rpcCall(String method, List<dynamic> params) async {
    if (_rpcService == null) return null;
    return _rpcService!.rpcCall(
      chainId: _activeChain.chainId,
      primaryRpcUrl: _activeChain.rpcUrl,
      method: method,
      params: params,
    );
  }

  Future<bool> testRpcUrl(String rpcUrl) async {
    if (_rpcService == null) return false;
    return _rpcService!.testRpcUrl(rpcUrl);
  }

  /// Returns the chain id an RPC endpoint reports via `eth_chainId`, or null if
  /// the endpoint is unreachable / returns an invalid response. Used to verify
  /// a custom network's RPC actually serves the chain id the user entered.
  Future<int?> getRpcChainId(String rpcUrl) async {
    if (_rpcService == null) return null;
    return _rpcService!.getChainIdForRpcUrl(rpcUrl);
  }

  // ─── GAS ESTIMATION ──────────────────────────────

  Future<Map<String, dynamic>> getGasPriceData() async {
    final url = AppEnvironment.blockchain('/${_activeChain.chainId}/gas-price');
    try {
      final response = await _httpClientService
          .sendWithRetry(() => _httpClientService.client.get(url))
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        final asMap = _asMap(decoded);
        if (asMap != null) {
          return asMap;
        }
      }
    } catch (e) {
      debugPrint('Failed to fetch gas price from backend: $e');
    }

    // Fallback to raw RPC if backend fails
    final result = await _rpcCall('eth_gasPrice', []);
    if (result is String &&
        result.startsWith('0x') &&
        RegExp(r'^[0-9a-fA-F]+$').hasMatch(result.substring(2))) {
      final gasPriceWei = BigInt.parse(result.substring(2), radix: 16);
      return {
        'gasPrice': gasPriceWei.toString(),
        'gasPriceInGwei': _scaledBigIntToDouble(gasPriceWei, 9).toString(),
      };
    }
    return {'gasPrice': '20000000000', 'gasPriceInGwei': '20.0'};
  }

  Future<double> getGasPrice() async {
    final data = await getGasPriceData();
    return double.tryParse(data['gasPriceInGwei']?.toString() ?? '20.0') ??
        20.0;
  }

  Future<Map<String, dynamic>> estimateGasFee({
    double nativePriceUsd = 0,
  }) async {
    final gasPriceGwei = await getGasPrice();
    const gasLimit = 21000;
    final gasPriceWei = BigInt.parse(
      (gasPriceGwei * 1000000000).round().toString(),
    );
    final totalFeeWei = gasPriceWei * BigInt.from(gasLimit);
    final totalFeeNative = _scaledBigIntToDouble(totalFeeWei, 18);
    return {
      'gasGwei': gasPriceGwei,
      'gasLimitUnits': gasLimit.toDouble(),
      'totalFeeEth': totalFeeNative,
      'totalFeeUsd': totalFeeNative * nativePriceUsd,
      'totalFeeWei': totalFeeWei,
    };
  }

  Map<String, dynamic>? _asMap(dynamic value) {
    if (value is Map<String, dynamic>) {
      return value;
    }
    if (value is Map) {
      return value.map((key, entryValue) => MapEntry('$key', entryValue));
    }
    return null;
  }

  // ─── PRICE DATA DELEGATION ───────────────────────

  Future<List<double>> getPriceHistory(String coinId, {int days = 7}) async {
    if (_priceService == null) return [];
    return _priceService!.getPriceHistory(coinId, days: days);
  }

  Future<List<double>> getPriceHistoryForTimeframe(
    String coinId,
    String timeframe,
  ) async {
    if (_priceService == null) return [];
    if (timeframe == '5M') {
      return _priceService!.getPriceHistoryRange(
        coinId,
        window: const Duration(minutes: 5),
      );
    }
    if (timeframe == '1H') {
      return _priceService!.getPriceHistoryRange(
        coinId,
        window: const Duration(hours: 1),
      );
    }

    int days = 7;
    switch (timeframe) {
      case '1D':
        days = 1;
        break;
      case '1W':
        days = 7;
        break;
      case '1M':
        days = 30;
        break;
      case '1Y':
        days = 365;
        break;
    }
    return getPriceHistory(coinId, days: days);
  }

  Future<Map<String, double>> getTokenPrices(List<String> tokenIds) async {
    if (_priceService == null) return {};
    return _priceService!.getTokenPrices(tokenIds);
  }

  void setLivePriceTrackingForTokens(
    List<Token> tokens, {
    Duration? interval,
    String scope = 'default',
  }) {
    final trackedIds = tokens
        .map((t) => t.coinGeckoId)
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet();

    if (trackedIds.isEmpty) {
      final removedIds = _trackedPriceIdsByScope.remove(scope);
      final removedInterval = _livePriceIntervalsByScope.remove(scope);
      if (removedIds != null || removedInterval != null) {
        _reconfigureLivePriceTimer();
      }
      return;
    }

    // Cadence comes from runtime policy so operators can slow polling during
    // provider quota pressure without shipping a client build.
    final effectiveInterval =
        interval ??
        Duration(
          seconds: RuntimeConfigService
              .instance
              .snapshot
              .priceRefreshIntervalSeconds,
        );
    final prevIds = _trackedPriceIdsByScope[scope];
    final prevInterval = _livePriceIntervalsByScope[scope];
    if (prevIds != null &&
        setEquals(prevIds, trackedIds) &&
        prevInterval == effectiveInterval &&
        (_livePriceTimer?.isActive == true ||
            _livePriceInitialDelayTimer?.isActive == true)) {
      return;
    }

    _trackedPriceIdsByScope[scope] = trackedIds;
    _livePriceIntervalsByScope[scope] = effectiveInterval;
    _reconfigureLivePriceTimer();
  }

  void clearLivePriceTracking({String scope = 'default'}) {
    final removedIds = _trackedPriceIdsByScope.remove(scope);
    final removedInterval = _livePriceIntervalsByScope.remove(scope);
    if (removedIds != null || removedInterval != null) {
      _reconfigureLivePriceTimer();
    }
  }

  /// Refresh prices for given tokens — use in confirmation screens before signing
  /// Ensures latest quotes before user executes swap or transfer
  Future<void> refreshPricesBeforeConfirmation(List<Token> tokens) async {
    if (tokens.isEmpty) return;
    final coinIds = tokens
        .map((t) => t.coinGeckoId)
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toList();
    if (coinIds.isEmpty) return;

    try {
      final prices = await getTokenPrices(coinIds);
      if (prices.isEmpty) return;

      final updated = _walletTokens.map((token) {
        final id = token.coinGeckoId;
        if (id == null || id.isEmpty) return token;

        final nextPrice = prices[id];
        if (nextPrice == null || nextPrice <= 0) return token;

        final nextChange = prices['${id}_change'] ?? token.changePercent24h;
        if (nextPrice == token.priceUsd &&
            nextChange == token.changePercent24h) {
          return token;
        }

        return token.copyWith(
          valueUsd: token.balance * nextPrice,
          priceUsd: nextPrice,
          priceStatus: 'found',
          priceUpdatedAt: DateTime.now().toUtc(),
          changePercent24h: nextChange,
        );
      }).toList();

      _walletTokens = updated;
      notifyListeners();
    } catch (_) {
      // If refresh fails, proceed with existing prices
    }
  }

  Future<TokenMarketData?> getTokenMarketData(String coinId) async {
    if (_priceService == null) return null;
    final data = await _priceService!.getTokenMarketData(coinId);
    if (data == null) return null;
    return TokenMarketData(
      priceUsd: data.priceUsd,
      marketCapUsd: data.marketCapUsd,
      totalSupply: data.totalSupply,
      circulatingSupply: data.circulatingSupply,
      genesisDate: data.genesisDate,
      changePercent24h: data.changePercent24h,
    );
  }

  Future<TokenMarketData?> getBackendTokenMarketData(
    String contractAddress,
  ) async {
    final normalized = contractAddress.trim();
    final addressRegex = RegExp(r'^0x[a-fA-F0-9]{40}$');
    if (!addressRegex.hasMatch(normalized)) return null;

    final url = AppEnvironment.blockchain(
      '/${_activeChain.chainId}/token-details/$normalized',
    );

    try {
      final response = await _httpClientService
          .sendWithRetry(() => _httpClientService.client.get(url))
          .timeout(_backendDiscoveryTimeout);
      if (response.statusCode != 200) return null;

      final decoded = jsonDecode(response.body);
      final data = _asMap(decoded);
      if (data == null) return null;
      return TokenMarketData(
        priceUsd: _toDouble(data['priceUsd']),
        marketCapUsd: _nullableDouble(data['marketCapUsd']),
        totalSupply: null,
        circulatingSupply: null,
        genesisDate: (data['createdAt'] as String?)?.trim(),
        changePercent24h: _nullableDouble(data['changePercent24h']),
      );
    } catch (_) {
      return null;
    }
  }

  // ─── BALANCE FETCHING ────────────────────────────

  Future<double> getNativeBalance(String address) async {
    if (activeFamily == ChainFamily.bitcoin) {
      final sats = await getNativeBalanceBaseUnits(address);
      return _scaledBigIntToDouble(sats, 8);
    }
    final balanceWei = await getNativeBalanceBaseUnits(address);
    return _scaledBigIntToDouble(balanceWei, 18);
  }

  Future<BigInt> getNativeBalanceBaseUnits(String address) async {
    if (activeFamily == ChainFamily.bitcoin) {
      final network = BitcoinProductNetwork.fromId(
        NetworkKey.bitcoinNetworkIdOf(activeNetworkKey),
      );
      return (await _bitcoinWallet.refresh(address, network)).totalSats;
    }
    final result = await _rpcCall('eth_getBalance', [address, 'latest']);
    if (result != null) {
      return BigInt.parse((result as String).substring(2), radix: 16);
    }
    return BigInt.zero;
  }

  Future<double> getEthBalance(String address) => getNativeBalance(address);

  Future<double> getTokenBalance(
    String walletAddress,
    String tokenAddress,
    int decimals,
  ) async {
    final balance = await getTokenBalanceBaseUnits(walletAddress, tokenAddress);
    return _scaledBigIntToDouble(balance, decimals);
  }

  Future<BigInt> getTokenBalanceBaseUnits(
    String walletAddress,
    String tokenAddress,
  ) async {
    final data = '0x70a08231${_padAddress(walletAddress)}';
    final result = await _rpcCall('eth_call', [
      {'to': tokenAddress, 'data': data},
      'latest',
    ]);
    if (result != null) {
      final hexStr = (result as String).substring(2);
      if (hexStr.isEmpty) return BigInt.zero;
      return BigInt.parse(hexStr, radix: 16);
    }
    return BigInt.zero;
  }

  Future<CustomTokenDefinition?> detectTokenByContract(
    String contractAddress,
  ) async {
    final normalized = contractAddress.trim();
    // EVM addresses must be 0x-prefixed hex. For Solana (base58 mint) and
    // Tron (T-prefixed base58) we skip this guard and let searchTokensFromBackend
    // route to the correct chain endpoint via activeNetworkKey.
    if (activeFamily == ChainFamily.evm) {
      final addressRegex = RegExp(r'^0x[a-fA-F0-9]{40}$');
      if (!addressRegex.hasMatch(normalized)) return null;
    }

    final backendSearchResults = await searchTokensFromBackend(
      normalized,
      limit: 12,
    );
    for (final token in backendSearchResults) {
      if ((token.contractAddress ?? '').toLowerCase() !=
          normalized.toLowerCase()) {
        continue;
      }
      if (token.symbol.trim().isEmpty || token.decimals < 0) {
        continue;
      }
      return CustomTokenDefinition(
        symbol: token.symbol.toUpperCase(),
        name: token.name,
        address: normalized,
        decimals: token.decimals,
        coinGeckoId: token.coinGeckoId,
        imageUrl:
            token.imageUrl ??
            trustWalletTokenLogoUrl(_activeChain.chainId, normalized),
        networkKey: token.networkKey ?? activeNetworkKey,
        tokenStandard: token.tokenStandard,
      );
    }

    final backendDetails = await _fetchBackendTokenMetadata(normalized);
    if (backendDetails != null) {
      return backendDetails;
    }

    // On-chain ABI calls only work for EVM.
    if (activeFamily != ChainFamily.evm) return null;

    final symbol = await _ethCallString(normalized, '0x95d89b41');
    final name = await _ethCallString(normalized, '0x06fdde03');
    final decimalsRaw = await _ethCallUint(normalized, '0x313ce567');

    int? decimals;
    if (decimalsRaw != null) {
      if (decimalsRaw >= BigInt.zero && decimalsRaw <= BigInt.from(255)) {
        decimals = decimalsRaw.toInt();
      } else {
        debugPrint('Invalid decimals value: $decimalsRaw');
        return null;
      }
    }

    if (symbol == null || symbol.isEmpty || decimals == null) return null;

    return CustomTokenDefinition(
      symbol: symbol.toUpperCase(),
      name: (name == null || name.isEmpty) ? symbol.toUpperCase() : name,
      address: normalized,
      decimals: decimals,
      coinGeckoId: null,
      imageUrl: trustWalletTokenLogoUrl(_activeChain.chainId, normalized),
      networkKey: activeNetworkKey,
      tokenStandard: TokenStandard.erc20,
    );
  }

  Future<CustomTokenDefinition?> _fetchBackendTokenMetadata(
    String contractAddress,
  ) async {
    final url = activeFamily == ChainFamily.evm
        ? AppEnvironment.blockchain(
            '/${_activeChain.chainId}/token-details/$contractAddress',
          )
        : AppEnvironment.blockchain(
            '/networks/${Uri.encodeComponent(activeNetworkKey)}/token-details/$contractAddress',
          );

    try {
      final response = await _httpClientService
          .sendWithRetry(() => _httpClientService.client.get(url))
          .timeout(_backendDiscoveryTimeout);
      if (response.statusCode != 200) {
        return null;
      }
      final decoded = jsonDecode(response.body);
      final data = _asMap(decoded);
      if (data == null) {
        return null;
      }
      final symbol = (data['symbol'] as String?)?.trim() ?? '';
      final name = (data['name'] as String?)?.trim() ?? '';
      final rawDecimals = _toInt(data['decimals']);
      if (symbol.isEmpty || rawDecimals == null || rawDecimals < 0) {
        return null;
      }
      final decimals = rawDecimals.clamp(0, 255);
      return CustomTokenDefinition(
        symbol: symbol.toUpperCase(),
        name: name.isEmpty ? symbol.toUpperCase() : name,
        address: contractAddress,
        decimals: decimals,
        coinGeckoId: (data['coinGeckoId'] as String?)?.trim(),
        imageUrl: (data['imageUrl'] as String?)?.trim().isNotEmpty == true
            ? (data['imageUrl'] as String?)?.trim()
            : trustWalletTokenLogoUrl(_activeChain.chainId, contractAddress),
        networkKey: _asTrimmedString(data['networkKey']) ?? activeNetworkKey,
        tokenStandard: _asTrimmedString(data['tokenStandard']) == null
            ? _defaultTokenStandardForActiveNetwork(isNative: false)
            : TokenStandardCodec.fromWireValue(
                _asTrimmedString(data['tokenStandard']),
              ),
      );
    } catch (_) {
      return null;
    }
  }

  Future<String?> _ethCallString(
    String contractAddress,
    String methodId,
  ) async {
    final result = await _rpcCall('eth_call', [
      {'to': contractAddress, 'data': methodId},
      'latest',
    ]);
    if (result is! String || !result.startsWith('0x') || result.length <= 2) {
      return null;
    }
    return decodeAbiStringResult(result);
  }

  Future<BigInt?> _ethCallUint(String contractAddress, String methodId) async {
    final result = await _rpcCall('eth_call', [
      {'to': contractAddress, 'data': methodId},
      'latest',
    ]);
    if (result is! String || !result.startsWith('0x') || result.length <= 2) {
      return null;
    }
    final hex = result.substring(2);
    if (hex.isEmpty) return null;
    try {
      return BigInt.parse(hex, radix: 16);
    } catch (_) {
      return null;
    }
  }

  // ─── TOKEN LIST ──────────────────────────────────

  Future<void> requestTransactionBalanceRefresh({
    required String walletAddress,
    required String networkKey,
    String family = 'nft',
    String? operationReference,
  }) async {
    final policy = RuntimeConfigService.instance.snapshot;
    if (!policy.portfolioEnabled ||
        !policy.scopedBalancesEnabled ||
        !policy.refreshOnTransaction) {
      return;
    }
    if (!networkKey.trim().toLowerCase().startsWith('evm:')) {
      if (walletAddressLooksValidForNetwork(walletAddress, networkKey)) {
        await fetchWalletTokens(walletAddress, forceRefresh: true);
      }
      return;
    }
    final encodedNetworkKey = Uri.encodeComponent(networkKey);
    try {
      await _walletBackendAuthService
          .sendAuthorized(
            walletAddress,
            (headers) => _httpClientService.sendWithRetry(
              () => _httpClientService.client.post(
                AppEnvironment.blockchain(
                  '/networks/$encodedNetworkKey/balances/refresh',
                ),
                headers: headers,
                body: jsonEncode({
                  'walletAddress': walletAddress,
                  'reason': 'transaction',
                  'family': family,
                  if (operationReference != null &&
                      operationReference.trim().isNotEmpty)
                    'operationReference': operationReference,
                }),
              ),
            ),
            const {'Content-Type': 'application/json'},
          )
          .timeout(const Duration(seconds: 8));
    } catch (error) {
      debugPrint('[Balances] Transaction refresh hint failed: $error');
    }
  }

  Future<void> requestActiveBalanceRefresh({String reason = 'entry'}) async {
    final policy = RuntimeConfigService.instance.snapshot;
    final reasonEnabled = switch (reason) {
      'entry' => policy.refreshOnEntry,
      'resume' => policy.refreshOnResume,
      _ => true,
    };
    if (!policy.portfolioEnabled ||
        !policy.scopedBalancesEnabled ||
        !policy.refreshQueueEnabled ||
        !policy.workerEnabled ||
        !reasonEnabled) {
      return;
    }
    final walletAddress = activeWalletAddress.trim().isNotEmpty
        ? activeWalletAddress.trim()
        : await _storageService.getWalletAddress();
    if (walletAddress == null || walletAddress.isEmpty) return;
    await BalanceRefreshCoordinator.instance.runExclusive(
      wallet: walletAddress,
      networkKey: activeNetworkKey,
      reason: reason,
      work: (generation) async {
        final requestedNetworkKey = activeNetworkKey;
        bool canApply() =>
            activeWalletAddress.trim() == walletAddress &&
            activeNetworkKey == requestedNetworkKey &&
            BalanceRefreshCoordinator.instance.isCurrent(
              walletAddress,
              requestedNetworkKey,
              generation,
            );
        if (!canApply()) {
          return;
        }
        final forceRead =
            forceLocalScopedReadForReason(reason) || reason == 'resume';
        if (NetworkKey.familyOf(requestedNetworkKey) != ChainFamily.evm ||
            forceRead) {
          await fetchWalletTokens(
            walletAddress,
            forceRefresh: forceRead,
            applyGuard: canApply,
          );
          if (NetworkKey.familyOf(requestedNetworkKey) != ChainFamily.evm) {
            return;
          }
        }
        final encodedNetworkKey = Uri.encodeComponent(requestedNetworkKey);
        try {
          await _walletBackendAuthService
              .sendAuthorized(
                walletAddress,
                (headers) => _httpClientService.sendWithRetry(
                  () => _httpClientService.client.post(
                    AppEnvironment.blockchain(
                      '/networks/$encodedNetworkKey/balances/refresh',
                    ),
                    headers: headers,
                    body: jsonEncode({
                      'walletAddress': walletAddress,
                      'reason': reason,
                    }),
                  ),
                ),
                const {'Content-Type': 'application/json'},
              )
              .timeout(const Duration(seconds: 8));
        } catch (error) {
          debugPrint('[Balances] Refresh hint failed: $error');
        }
      },
    );
  }

  Future<List<Token>> fetchWalletTokens(
    String walletAddress, {
    int? chainId,
    bool forceRefresh = false,
    bool Function()? applyGuard,
  }) async {
    // For non-EVM families, use the full activeNetworkKey; chainId is irrelevant.
    final effectiveNetworkKey =
        chainId == BitcoinLegacyUiIds.mainnet ||
            chainId == BitcoinLegacyUiIds.testnet4
        ? BitcoinLegacyUiIds.networkKey(chainId!)
        : _isActiveNonEvmTokenRequest(chainId)
        ? activeNetworkKey
        : NetworkKey.evm(chainId ?? _activeChain.chainId);
    final requestedChainId = _walletTokenChainIdForRequest(chainId);
    if (NetworkKey.familyOf(effectiveNetworkKey) != ChainFamily.bitcoin &&
        !walletAddressLooksValidForNetwork(
          walletAddress,
          effectiveNetworkKey,
        )) {
      debugPrint(
        'Skipping wallet token fetch for invalid ${NetworkKey.familyOf(effectiveNetworkKey).wireValue} address: $walletAddress',
      );
      return const <Token>[];
    }
    // Non-EVM chains must use a network-key-based cache key to avoid colliding
    // with an EVM chain that happens to share the same numeric chainId slot.
    final cacheKey =
        NetworkKey.familyOf(effectiveNetworkKey) == ChainFamily.bitcoin ||
            _isActiveNonEvmTokenRequest(chainId)
        ? _walletTokenStateKeyForNetwork(effectiveNetworkKey, walletAddress)
        : _walletTokenStateKey(requestedChainId, walletAddress);
    final now = DateTime.now();
    final existingState = _walletTokenStates[cacheKey];

    final cached = _walletTokensCache[cacheKey];
    final cachedIsFresh =
        cached != null &&
        !cached.isStale &&
        now.difference(cached.fetchedAt) < _walletTokensCacheTtl;
    if (!forceRefresh && cached != null && cachedIsFresh) {
      _setWalletTokenState(
        cacheKey,
        WalletTokenState(
          tokens: List<Token>.from(cached.tokens),
          source: cached.source,
          isLoading: false,
          isStale: cached.isStale,
          lastUpdatedAt: cached.fetchedAt,
          message: cached.message,
        ),
        chainId: requestedChainId,
        notify: true,
      );
      return cached.tokens;
    }

    final inFlight = _walletTokensInFlight[cacheKey];
    if (inFlight != null && !forceRefresh) {
      if (existingState != null && !existingState.isLoading) {
        _setWalletTokenState(
          cacheKey,
          existingState.copyWith(isLoading: true),
          chainId: requestedChainId,
          notify: true,
        );
      }
      return inFlight;
    }

    _setWalletTokenState(
      cacheKey,
      WalletTokenState(
        tokens: List<Token>.from(
          existingState?.tokens ?? cached?.tokens ?? const [],
        ),
        source: existingState?.source ?? cached?.source ?? 'none',
        isLoading: true,
        isStale:
            existingState?.isStale ??
            (cached != null && (!cachedIsFresh || cached.isStale)),
        lastUpdatedAt: existingState?.lastUpdatedAt ?? cached?.fetchedAt,
        message: existingState?.message ?? cached?.message,
      ),
      chainId: requestedChainId,
      notify: true,
    );

    final future = _fetchWalletTokensFresh(
      walletAddress,
      cacheKey,
      requestedChainId,
      requestedNetworkKey: effectiveNetworkKey,
      applyGuard: applyGuard,
    );
    _walletTokensInFlight[cacheKey] = future;
    void clearInFlight() {
      if (identical(_walletTokensInFlight[cacheKey], future)) {
        _walletTokensInFlight.remove(cacheKey);
      }
    }

    unawaited(
      future.then<void>(
        (_) => clearInFlight(),
        onError: (Object _, StackTrace _) => clearInFlight(),
      ),
    );
    return future;
  }

  Future<void> refreshBitcoinAccountAfterTransaction(
    String identity,
    BitcoinProductNetwork network, {
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent()) return;
    final key = _walletTokenStateKeyForNetwork(network.networkKey, identity);
    _bitcoinRefreshEpochs[key] = (_bitcoinRefreshEpochs[key] ?? 0) + 1;
    _bitcoinWallet.invalidate(identity, network);
    _walletTokensCache.remove(key);
    await fetchWalletTokens(
      identity,
      chainId: network == BitcoinProductNetwork.mainnet
          ? BitcoinLegacyUiIds.mainnet
          : BitcoinLegacyUiIds.testnet4,
      forceRefresh: true,
      applyGuard: isCurrent,
    );
  }

  Future<List<Token>> refreshWalletTokens(
    String walletAddress, {
    int? chainId,
  }) {
    return fetchWalletTokens(
      walletAddress,
      chainId: chainId,
      forceRefresh: true,
    );
  }

  void applyOptimisticSwap({
    required String walletAddress,
    required int chainId,
    required Token fromToken,
    required Token toToken,
    required String fromAmountText,
    required String toAmountText,
  }) {
    final cacheKey = _walletTokenStateKey(chainId, walletAddress);
    final now = DateTime.now();
    final fromAmount = _parseOptimisticTokenAmount(fromAmountText);
    final toAmount = _parseOptimisticTokenAmount(toAmountText);
    if (fromAmount <= 0 && toAmount <= 0) {
      return;
    }

    final existingTokens = getCachedWalletTokens(
      walletAddress,
      chainId: chainId,
    );
    final updatedTokens = _applyOptimisticSwapToTokens(
      existingTokens,
      fromToken: fromToken,
      toToken: toToken,
      fromAmount: fromAmount,
      toAmount: toAmount,
    );

    _walletTokensCache[cacheKey] = _WalletTokensCacheEntry(
      tokens: List<Token>.from(updatedTokens),
      fetchedAt: now,
      source: 'optimistic',
      isStale: true,
    );

    final existingState = _walletTokenStates[cacheKey];
    _setWalletTokenState(
      cacheKey,
      (existingState ??
              const WalletTokenState(
                tokens: [],
                source: 'optimistic',
                isLoading: false,
                isStale: true,
              ))
          .copyWith(
            tokens: updatedTokens,
            source: 'optimistic',
            isLoading: false,
            isStale: true,
            lastUpdatedAt: now,
            message: 'Refreshing wallet balances...',
          ),
      chainId: chainId,
      notify: true,
    );

    unawaited(
      _syncHomeSnapshotForWallet(walletAddress, chainId, updatedTokens),
    );
  }

  List<Token> _applyOptimisticSwapToTokens(
    List<Token> source, {
    required Token fromToken,
    required Token toToken,
    required double fromAmount,
    required double toAmount,
  }) {
    final next = List<Token>.from(source);

    if (fromAmount > 0) {
      final fromIndex = next.indexWhere(
        (token) => _tokensMatch(token, fromToken),
      );
      if (fromIndex >= 0) {
        final current = next[fromIndex];
        final nextBalance = max(0.0, current.balance - fromAmount);
        next[fromIndex] = _copyTokenWithBalance(current, nextBalance);
      }
    }

    if (toAmount > 0) {
      final toIndex = next.indexWhere((token) => _tokensMatch(token, toToken));
      if (toIndex >= 0) {
        final current = next[toIndex];
        next[toIndex] = _copyTokenWithBalance(
          current,
          current.balance + toAmount,
        );
      } else {
        next.add(_copyTokenWithBalance(toToken, toAmount));
      }
    }

    return next;
  }

  bool _tokensMatch(Token a, Token b) {
    final aAddress = (a.contractAddress ?? '').trim().toLowerCase();
    final bAddress = (b.contractAddress ?? '').trim().toLowerCase();
    if (aAddress.isNotEmpty || bAddress.isNotEmpty) {
      return aAddress.isNotEmpty && aAddress == bAddress;
    }
    return a.symbol.trim().toLowerCase() == b.symbol.trim().toLowerCase();
  }

  Token _copyTokenWithBalance(Token token, double nextBalance) {
    final nextUnitPrice = token.unitPriceUsd;
    return token.copyWith(
      balance: nextBalance,
      valueUsd: nextUnitPrice > 0
          ? nextBalance * nextUnitPrice
          : token.valueUsd,
    );
  }

  double _parseOptimisticTokenAmount(String rawValue) {
    final normalized = rawValue.trim().replaceAll(',', '');
    if (normalized.isEmpty) {
      return 0.0;
    }
    return double.tryParse(normalized) ?? 0.0;
  }

  Future<List<Token>> _fetchBitcoinWalletTokens(
    String identity,
    String cacheKey,
    int chainId,
    String networkKey,
    bool Function()? applyGuard,
  ) async {
    final epoch = _bitcoinRefreshEpochs[cacheKey] ?? 0;
    bool current() =>
        (_bitcoinRefreshEpochs[cacheKey] ?? 0) == epoch &&
        (applyGuard?.call() ?? true);
    final previous =
        _walletTokenStates[cacheKey]?.tokens ??
        _walletTokensCache[cacheKey]?.tokens ??
        const <Token>[];
    try {
      final network = BitcoinProductNetwork.fromId(
        NetworkKey.bitcoinNetworkIdOf(networkKey),
      );
      final snapshot = await _bitcoinWallet.refresh(
        identity,
        network,
        force: true,
        isCurrent: current,
      );
      if (!current()) return previous;
      final chain = network == BitcoinProductNetwork.mainnet
          ? BitcoinCatalog.mainnet
          : BitcoinCatalog.testnet4;
      // Presentation conversion only. Send amounts and fees use the snapshot's BigInt sats.
      final token = Token(
        symbol: 'BTC',
        name: chain.name,
        balance: _scaledBigIntToDouble(snapshot.totalSats, 8),
        valueUsd: 0,
        changePercent24h: 0,
        decimals: 8,
        imageUrl: chain.logoUrl,
        coinGeckoId: chain.coinGeckoId,
        networkKey: networkKey,
        tokenStandard: TokenStandard.native,
      );
      final enriched = await _tokenPortfolioModule.enrichTokensWithPrices([
        token,
      ], nativeCoinGeckoId: chain.coinGeckoId);
      if (!current()) return previous;
      final fetched = DateTime.now().toUtc();
      _walletTokensCache[cacheKey] = _WalletTokensCacheEntry(
        tokens: enriched,
        fetchedAt: fetched,
        source: 'bitcoin-hd',
      );
      _setWalletTokenState(
        cacheKey,
        WalletTokenState(
          tokens: enriched,
          source: 'bitcoin-hd',
          isLoading: false,
          isStale: false,
          lastUpdatedAt: fetched,
        ),
        chainId: chainId,
        notify: true,
      );
      return enriched;
    } catch (_) {
      if (!current()) return previous;
      _setWalletTokenState(
        cacheKey,
        WalletTokenState(
          tokens: previous,
          source: 'bitcoin-hd',
          isLoading: false,
          isStale: true,
          message: 'Bitcoin network data is unavailable',
        ),
        chainId: chainId,
        notify: true,
      );
      rethrow;
    }
  }

  Future<List<Token>> _fetchWalletTokensFresh(
    String walletAddress,
    String cacheKey,
    int requestedChainId, {
    String? requestedNetworkKey,
    bool Function()? applyGuard,
  }) async {
    final effectiveNetworkKey =
        requestedNetworkKey ?? NetworkKey.evm(requestedChainId);
    final effectiveFamily = NetworkKey.familyOf(effectiveNetworkKey);
    if (effectiveFamily == ChainFamily.bitcoin) {
      return _fetchBitcoinWalletTokens(
        walletAddress,
        cacheKey,
        requestedChainId,
        effectiveNetworkKey,
        applyGuard,
      );
    }
    final isNonEvm =
        effectiveFamily == ChainFamily.solana ||
        effectiveFamily == ChainFamily.tron;
    final customTokenChainKey = _customTokenChainKeyForNetwork(
      effectiveNetworkKey,
      requestedChainId,
    );

    final previousState = _walletTokenStates[cacheKey];
    final previousTokens = List<Token>.from(
      previousState?.tokens ?? _walletTokensCache[cacheKey]?.tokens ?? const [],
    );
    final discovered = await _fetchWalletTokensFromBackend(
      walletAddress,
      requestedChainId,
      networkKey: effectiveNetworkKey,
    );
    if (applyGuard?.call() == false) return previousTokens;
    if (discovered != null) {
      _lastDiscoverySource = discovered.source;
      _lastDiscoveryPartialFailure = discovered.partialFailure;
      _lastDiscoveryTokenCount = discovered.tokenCount;
      _lastDiscoveryMessage = discovered.message;

      // Balance discovery is useful on its own. Publish it before optional
      // metadata and price enrichment so a slow/free-tier provider cannot
      // keep the wallet row spinner active.
      final fallbackNativeToken = legacyNativeToken(
        allChains,
        _activeChain,
        requestedChainId,
        effectiveNetworkKey,
      );
      final discoveredForNetwork = discovered.tokens
          .where((token) => _tokenMatchesNetwork(token, effectiveNetworkKey))
          .toList(growable: false);
      final initialTokens = ensureNativeTokenPresent(
        discovered.partialFailure && isNonEvm
            ? preserveMissingTokensOnPartial(
                discoveredForNetwork,
                previousTokens,
                nativeObserved: discovered.nativeObserved,
                splObserved: discovered.splObserved,
              )
            : discoveredForNetwork,
        nativeToken: fallbackNativeToken,
      );
      if (initialTokens.isNotEmpty) {
        final balanceFetchedAt = DateTime.now();
        _walletTokensCache[cacheKey] = _WalletTokensCacheEntry(
          tokens: List<Token>.from(initialTokens),
          fetchedAt: balanceFetchedAt,
          source: discovered.source,
          isStale: discovered.partialFailure,
          message: discovered.message,
        );
        _setWalletTokenState(
          cacheKey,
          WalletTokenState(
            tokens: List<Token>.from(initialTokens),
            source: discovered.source,
            isLoading: true,
            isStale: discovered.partialFailure,
            lastUpdatedAt: balanceFetchedAt,
            message: discovered.message,
          ),
          chainId: requestedChainId,
          notify: true,
        );
      }

      // --- Enrich discovered tokens with CoinGecko prices when backend omits them ---
      final String? nativeCoinGeckoId;
      if (effectiveFamily == ChainFamily.solana) {
        nativeCoinGeckoId = 'solana';
      } else if (effectiveFamily == ChainFamily.tron) {
        nativeCoinGeckoId = 'tron';
      } else {
        nativeCoinGeckoId = allChains
            .firstWhere(
              (chain) => chain.chainId == requestedChainId,
              orElse: () => _activeChain,
            )
            .coinGeckoId;
      }

      final discoveredHasNative = discovered.tokens.any(
        (token) =>
            (token.contractAddress == null ||
                token.contractAddress!.trim().isEmpty) ||
            token.effectiveTokenStandard == TokenStandard.native,
      );
      double resolvedFallbackNativeBalance = 0.0;
      if (!discoveredHasNative &&
          effectiveFamily == ChainFamily.evm &&
          requestedChainId == _activeChain.chainId) {
        try {
          resolvedFallbackNativeBalance = await getNativeBalance(
            walletAddress,
          ).timeout(const Duration(seconds: 4));
        } catch (_) {
          resolvedFallbackNativeBalance = 0.0;
        }
        if (applyGuard?.call() == false) return previousTokens;
      }
      final nativeTokenWithBalance = legacyNativeToken(
        allChains,
        _activeChain,
        requestedChainId,
        effectiveNetworkKey,
        balance: resolvedFallbackNativeBalance,
      );
      final discoveredWithNative = ensureNativeTokenPresent(
        discovered.tokens,
        nativeToken: nativeTokenWithBalance,
      );

      final enriched = await _tokenPortfolioModule.enrichTokensWithPrices(
        discoveredWithNative,
        nativeCoinGeckoId: nativeCoinGeckoId,
      );
      if (applyGuard?.call() == false) return previousTokens;

      // Merge custom tokens that weren't discovered by the backend.
      final customTokens = _customTokens[customTokenChainKey] ?? const [];
      final merged = await _tokenPortfolioModule.mergeMissingCustomTokens(
        walletAddress: walletAddress,
        existing: enriched,
        customTokens: customTokens,
      );
      if (applyGuard?.call() == false) return previousTokens;

      // Canonical stablecoins are safety defaults and must remain selectable
      // even at zero balance or when backend discovery already found assets.
      final supplemental = await _tokenPortfolioModule
          .collectSupplementalKnownTokens(
            walletAddress: walletAddress,
            existing: merged,
            knownTokens: _getWellKnownTokens(
              requestedChainId,
              networkKey: effectiveNetworkKey,
            ),
          );
      if (applyGuard?.call() == false) return previousTokens;
      if (supplemental.isNotEmpty) {
        merged.addAll(supplemental);
      }

      final scopedMerged = merged
          .where((token) => _tokenMatchesNetwork(token, effectiveNetworkKey))
          .toList(growable: false);
      final scopedPrevious = previousTokens
          .where((token) => _tokenMatchesNetwork(token, effectiveNetworkKey))
          .toList(growable: false);
      final partialTokens = discovered.partialFailure && isNonEvm
          ? preserveMissingTokensOnPartial(
              scopedMerged,
              scopedPrevious,
              nativeObserved: discovered.nativeObserved,
              splObserved: discovered.splObserved,
            )
          : scopedMerged;
      final nextTokens = ensureNativeTokenPresent(
        partialTokens.isEmpty && scopedPrevious.isNotEmpty
            ? scopedPrevious
            : partialTokens,
        nativeToken: nativeTokenWithBalance,
      );
      final nextMessage = scopedMerged.isEmpty && scopedPrevious.isNotEmpty
          ? (discovered.message ??
                'Using cached wallet tokens because the latest backend refresh returned no token entries.')
          : discovered.message;
      final nextStale =
          (scopedMerged.isEmpty && scopedPrevious.isNotEmpty) ||
          discovered.partialFailure;
      final fetchedAt = DateTime.now();
      _walletTokensCache[cacheKey] = _WalletTokensCacheEntry(
        tokens: List<Token>.from(nextTokens),
        fetchedAt: fetchedAt,
        source: discovered.source,
        isStale: nextStale,
        message: nextMessage,
      );
      _setWalletTokenState(
        cacheKey,
        WalletTokenState(
          tokens: List<Token>.from(nextTokens),
          source: discovered.source,
          isLoading: false,
          isStale: nextStale,
          lastUpdatedAt: fetchedAt,
          message: nextMessage,
        ),
        chainId: requestedChainId,
        notify: true,
      );
      unawaited(
        _syncHomeSnapshotForWallet(walletAddress, requestedChainId, nextTokens),
      );
      return nextTokens;
    }

    // Non-EVM families (Solana, Tron) have no local RPC fallback — the backend
    // adapter is the only data source. Return whatever we already cached.
    if (isNonEvm) {
      final fetchedAt = DateTime.now();
      _lastDiscoveryPartialFailure = true;
      _lastDiscoverySource = 'fallback';
      _lastDiscoveryMessage =
          'Balance data is temporarily unavailable for this network.';
      final scopedPrevious = previousTokens
          .where((token) => _tokenMatchesNetwork(token, effectiveNetworkKey))
          .toList(growable: false);
      final fallbackTokens = scopedPrevious.isNotEmpty
          ? scopedPrevious
          : const <Token>[];
      _walletTokensCache[cacheKey] = _WalletTokensCacheEntry(
        tokens: List<Token>.from(fallbackTokens),
        fetchedAt: fetchedAt,
        source: 'fallback',
        isStale: true,
        message: fallbackTokens.isNotEmpty
            ? 'Using cached tokens - backend temporarily unavailable.'
            : _lastDiscoveryMessage,
      );
      _setWalletTokenState(
        cacheKey,
        WalletTokenState(
          tokens: List<Token>.from(fallbackTokens),
          source: 'fallback',
          isLoading: false,
          isStale: true,
          lastUpdatedAt: fetchedAt,
          message: fallbackTokens.isNotEmpty
              ? 'Using cached tokens - backend temporarily unavailable.'
              : _lastDiscoveryMessage,
        ),
        chainId: requestedChainId,
        notify: true,
      );
      unawaited(
        _syncHomeSnapshotForWallet(
          walletAddress,
          requestedChainId,
          fallbackTokens,
        ),
      );
      return fallbackTokens;
    }

    final tokens = <Token>[];
    try {
      final nativeBalance = await getNativeBalance(walletAddress);
      final priceIds = <String>[];
      final requestedChain = allChains.firstWhere(
        (chain) => chain.chainId == requestedChainId,
        orElse: () => _activeChain,
      );
      final activeCoinGeckoId = requestedChain.coinGeckoId;
      if (activeCoinGeckoId != null && activeCoinGeckoId.isNotEmpty) {
        priceIds.add(activeCoinGeckoId);
      }

      final builtInTokens = _getWellKnownTokens(requestedChainId);
      final customTokens = _customTokens[customTokenChainKey] ?? const [];
      for (var t in builtInTokens) {
        if (t['coinGeckoId'] != null && t['coinGeckoId']!.isNotEmpty) {
          priceIds.add(t['coinGeckoId']!);
        }
      }
      for (final t in customTokens) {
        if (t.coinGeckoId != null && t.coinGeckoId!.isNotEmpty) {
          priceIds.add(t.coinGeckoId!);
        }
      }

      final prices = await getTokenPrices(priceIds);
      final nativePrice =
          (activeCoinGeckoId == null || activeCoinGeckoId.isEmpty)
          ? 0.0
          : (prices[activeCoinGeckoId] ?? 0.0);

      tokens.add(
        Token(
          symbol: requestedChain.symbol,
          name: requestedChain.name,
          balance: nativeBalance,
          valueUsd: nativeBalance * nativePrice,
          priceUsd: nativePrice,
          changePercent24h:
              (activeCoinGeckoId == null || activeCoinGeckoId.isEmpty)
              ? 0.0
              : (prices['${activeCoinGeckoId}_change'] ?? 0.0),
          imageUrl:
              requestedChain.logoUrl ??
              BlockchainCatalog.iconUrlForSymbol(requestedChain.symbol),
          coinGeckoId: activeCoinGeckoId,
          isCertified: true,
          networkKey: requestedChain.networkKey,
          tokenStandard: TokenStandard.native,
        ),
      );

      for (var tDef in builtInTokens) {
        final parsedDecimals = int.tryParse(tDef['decimals'] ?? '') ?? 18;
        final bal = await getTokenBalance(
          walletAddress,
          tDef['address']!,
          parsedDecimals,
        );
        final p = prices[tDef['coinGeckoId']] ?? 0;
        tokens.add(
          Token(
            symbol: tDef['symbol']!,
            name: tDef['name']!,
            contractAddress: tDef['address'],
            balance: bal,
            valueUsd: bal * p,
            priceUsd: p,
            changePercent24h: prices['${tDef['coinGeckoId']}_change'] ?? 0,
            decimals: parsedDecimals,
            imageUrl:
                tDef['imageUrl'] ??
                BlockchainCatalog.iconUrlForSymbol(tDef['symbol']!),
            coinGeckoId: tDef['coinGeckoId'],
            isCertified: true,
            networkKey: NetworkKey.evm(requestedChainId),
            tokenStandard: TokenStandard.erc20,
          ),
        );
      }

      // Added tokens should appear in wallet/home even when balance is zero.
      for (final custom in customTokens) {
        final address = custom.address;
        // Strictly check that the custom token belongs to the requested network
        // to prevent token leakage (e.g., BNB tokens showing up in Solana).
        final matchesNetwork =
            custom.networkKey == null ||
            custom.networkKey == requestedChain.networkKey;
        if (!matchesNetwork) continue;

        final alreadyAdded = tokens.any(
          (t) =>
              (t.contractAddress ?? '').toLowerCase() == address.toLowerCase(),
        );
        if (alreadyAdded) continue;
        final bal = await getTokenBalance(
          walletAddress,
          address,
          custom.decimals,
        );
        final price =
            (custom.coinGeckoId == null || custom.coinGeckoId!.isEmpty)
            ? 0.0
            : (prices[custom.coinGeckoId] ?? 0.0);
        final change =
            (custom.coinGeckoId == null || custom.coinGeckoId!.isEmpty)
            ? 0.0
            : (prices['${custom.coinGeckoId}_change'] ?? 0.0);
        tokens.add(
          Token(
            symbol: custom.symbol,
            name: custom.name,
            contractAddress: custom.address,
            balance: bal,
            valueUsd: bal * price,
            priceUsd: price,
            changePercent24h: change,
            decimals: custom.decimals,
            imageUrl: custom.imageUrl,
            coinGeckoId: custom.coinGeckoId,
            isCertified: custom.isCertified,
            networkKey: custom.networkKey ?? requestedChain.networkKey,
            tokenStandard: custom.tokenStandard,
          ),
        );
      }
    } catch (e) {
      debugPrint('Error fetching tokens: $e');
    }

    var finalTokens = tokens;
    String? fallbackMessage;
    var isStale = false;
    if (previousTokens.isNotEmpty && finalTokens.length <= 1) {
      finalTokens = previousTokens;
      fallbackMessage =
          'Using cached wallet tokens while the latest live refresh is incomplete.';
      isStale = true;
    }
    final fetchedAt = DateTime.now();
    if (applyGuard?.call() == false) return previousTokens;
    _walletTokensCache[cacheKey] = _WalletTokensCacheEntry(
      tokens: List<Token>.from(finalTokens),
      fetchedAt: fetchedAt,
      source: 'fallback',
      isStale: isStale,
      message: fallbackMessage,
    );
    _setWalletTokenState(
      cacheKey,
      WalletTokenState(
        tokens: List<Token>.from(finalTokens),
        source: 'fallback',
        isLoading: false,
        isStale: isStale,
        lastUpdatedAt: fetchedAt,
        message: fallbackMessage,
      ),
      chainId: requestedChainId,
      notify: true,
    );
    unawaited(
      _syncHomeSnapshotForWallet(walletAddress, requestedChainId, finalTokens),
    );
    return finalTokens;
  }

  Future<List<Token>> searchTokensFromBackend(
    String query, {
    int limit = 30,
  }) async {
    final trimmed = query.trim();
    final safeLimit = limit.clamp(1, 100);
    final parsed = <Token>[];

    final discoveryBases = [AppEnvironment.blockchain('').toString()];
    for (final base in discoveryBases) {
      final normalizedBase = base.endsWith('/')
          ? base.substring(0, base.length - 1)
          : base;

      // Use the network-key-based endpoint for non-EVM families so Solana
      // (SPL tokens) and Tron (TRC-20 tokens) can also be searched remotely.
      final String tokenSearchPath;
      if (activeFamily != ChainFamily.evm) {
        final encoded = Uri.encodeComponent(activeNetworkKey);
        tokenSearchPath = '$normalizedBase/networks/$encoded/token-search';
      } else {
        tokenSearchPath =
            '$normalizedBase/${_activeChain.chainId}/token-search';
      }

      final url = Uri.parse(
        tokenSearchPath,
      ).replace(queryParameters: {'q': trimmed, 'limit': '$safeLimit'});

      try {
        final response = await _httpClientService
            .sendWithRetry(() => _httpClientService.client.get(url))
            .timeout(_backendDiscoveryTimeout);
        if (response.statusCode != 200) continue;

        final decoded = jsonDecode(response.body);
        // Accept both {"tokens":[...]} style maps and bare [...] arrays.
        List<dynamic> list = const [];
        if (decoded is List) {
          list = decoded;
        } else if (decoded is Map<String, dynamic>) {
          // Try several common wrapper keys in order of likelihood.
          for (final key in const ['tokens', 'results', 'data', 'items']) {
            final candidate = decoded[key];
            if (candidate is List) {
              list = candidate;
              break;
            }
          }
        }
        for (final entry in list) {
          if (entry is! Map<String, dynamic>) continue;
          final symbol = (entry['symbol'] as String?)?.trim() ?? '';
          final name = (entry['name'] as String?)?.trim() ?? '';
          final contractAddress = (entry['contractAddress'] as String?)?.trim();
          if (symbol.isEmpty || name.isEmpty) {
            continue;
          }
          if (_tokenAddressLooksForeignForActiveNetwork(contractAddress)) {
            continue;
          }

          final tokenNetworkKey =
              _asTrimmedString(entry['networkKey']) ??
              (activeFamily == ChainFamily.evm
                  ? NetworkKey.evm(_activeChain.chainId)
                  : activeNetworkKey);
          final isNative =
              contractAddress == null ||
              contractAddress.isEmpty ||
              entry['isNative'] == true;
          final tokenStandard = _asTrimmedString(entry['tokenStandard']) == null
              ? _defaultTokenStandardForActiveNetwork(isNative: isNative)
              : TokenStandardCodec.fromWireValue(
                  _asTrimmedString(entry['tokenStandard']),
                );
          final token = Token(
            symbol: symbol,
            name: name,
            contractAddress: contractAddress,
            balance: 0,
            valueUsd: 0,
            priceUsd: _toDouble(entry['priceUsd']),
            priceStatus:
                _asTrimmedString(entry['priceStatus']) ??
                _asTrimmedString(entry['price_status']) ??
                (_toDouble(entry['priceUsd']) > 0
                    ? 'found'
                    : 'price_unavailable'),
            priceUpdatedAt: _parseProviderTimestamp(
              entry['priceUpdatedAt'] ?? entry['priceObservedAt'],
            ),
            changePercent24h: _toDouble(entry['changePercent24h']),
            decimals: (_toInt(entry['decimals']) ?? 0).clamp(0, 255),
            imageUrl: (entry['imageUrl'] as String?)?.trim(),
            coinGeckoId: _coinGeckoIdOrKnown(
              (entry['coinGeckoId'] ?? entry['id']) as String?,
              contractAddress,
              tokenNetworkKey,
            ),
            isCertified:
                entry['isCertified'] == true || entry['isNative'] == true,
            // PATCH: Preserve backend price source for DEX badges.
            priceSource:
                _asTrimmedString(entry['priceSource']) ??
                _asTrimmedString(entry['price_source']) ??
                'Unknown',
            // PATCH: Preserve backend DEX liquidity estimate when supplied.
            liquidityUsd: _nullableDouble(
              entry['liquidityUsd'] ?? entry['liquidity_usd'],
            ),
            // PATCH: Preserve backend DEX-only marker when supplied.
            isDexOnly:
                entry['isDexOnly'] == true || entry['is_dex_only'] == true,
            networkKey: tokenNetworkKey,
            tokenStandard: tokenStandard,
          );
          if (!_tokenMatchesActiveNetwork(token)) {
            continue;
          }

          parsed.add(token);
        }
        if (parsed.isNotEmpty) {
          return _deduplicateSearchTokens(parsed).take(safeLimit).toList();
        }
      } catch (_) {
        continue;
      }
    }
    return _localTokenSearchFallback(trimmed, safeLimit);
  }

  List<Token> _localTokenSearchFallback(String query, int limit) {
    final normalized = query.toLowerCase();
    final customTokens = (_customTokens[_customTokenChainKey] ?? const [])
        .map(
          (token) => Token(
            symbol: token.symbol,
            name: token.name,
            contractAddress: token.address,
            balance: 0,
            valueUsd: 0,
            changePercent24h: 0,
            decimals: token.decimals,
            imageUrl: token.imageUrl,
            coinGeckoId: token.coinGeckoId,
            isCertified: token.isCertified,
            networkKey: token.networkKey ?? activeNetworkKey,
            tokenStandard: token.tokenStandard,
          ),
        )
        .toList();
    final candidates = _deduplicateSearchTokens([
      ..._walletTokens.where(_tokenMatchesActiveNetwork),
      ...customTokens,
      ...customTokensForActiveChain.map(
        (token) => Token(
          symbol: token.symbol,
          name: token.name,
          contractAddress: token.address,
          balance: 0,
          valueUsd: 0,
          changePercent24h: 0,
          decimals: token.decimals,
          imageUrl: token.imageUrl,
          coinGeckoId: token.coinGeckoId,
          isCertified: token.isCertified,
          networkKey: token.networkKey ?? activeNetworkKey,
          tokenStandard: token.tokenStandard,
        ),
      ),
    ]);

    final filtered = candidates.where((token) {
      if (!_tokenMatchesActiveNetwork(token)) {
        return false;
      }
      if (normalized.isEmpty) {
        return true;
      }
      return token.symbol.toLowerCase().contains(normalized) ||
          token.name.toLowerCase().contains(normalized) ||
          (token.contractAddress?.toLowerCase().contains(normalized) ?? false);
    }).toList();
    return filtered.take(limit).toList();
  }

  List<Token> _deduplicateSearchTokens(List<Token> tokens) {
    final seen = <String>{};
    final result = <Token>[];
    for (final token in tokens) {
      final scope = token.networkKey?.trim().toLowerCase() ?? activeNetworkKey;
      final key =
          '$scope:${(token.contractAddress?.trim().isNotEmpty == true ? token.contractAddress : token.symbol)?.toLowerCase()}';
      if (!seen.add(key)) {
        continue;
      }
      result.add(token);
    }
    return result;
  }

  // ─── BACKEND DISCOVERY WITH CIRCUIT BREAKER ───────

  Future<_BackendWalletTokensResponse?> _fetchWalletTokensFromBackend(
    String walletAddress,
    int chainId, {
    String? networkKey,
  }) async {
    final now = DateTime.now();
    final discoveryBases = [AppEnvironment.blockchain('').toString()];

    for (final base in discoveryBases) {
      // Circuit breaker check
      final breaker = _circuitBreakers.putIfAbsent(
        'discovery_$base',
        () => CircuitBreakerState(
          currentBackoff: _circuitBreakerInitialBackoff,
          failureThreshold: _circuitBreakerFailureThreshold,
        ),
      );

      if (breaker.isOpen()) {
        debugPrint('Circuit breaker OPEN for discovery endpoint $base');
        continue;
      }

      final backoff = _backendDiscoveryBackoffUntil[base];
      if (backoff != null && now.isBefore(backoff)) continue;

      final normalizedBase = base.endsWith('/')
          ? base.substring(0, base.length - 1)
          : base;
      final resolvedNetworkKey = networkKey ?? NetworkKey.evm(chainId);
      final urls = _walletTokenDiscoveryUris(
        normalizedBase,
        resolvedNetworkKey,
        chainId,
        walletAddress,
      );

      for (var i = 0; i < urls.length; i++) {
        final url = urls[i];
        final isLastUrl = i == urls.length - 1;
        try {
          final response = await _httpClientService
              .sendWithRetry(() => _httpClientService.client.get(url))
              .timeout(_backendDiscoveryTimeout);

          if (response.statusCode == 200) {
            _backendDiscoveryBackoffUntil.remove(base);
            breaker.reset(_circuitBreakerInitialBackoff);
            final result = _parseBackendDiscoveredTokens(response.body);
            // If the new /networks/{networkKey}/... endpoint is not yet
            // recognised by the backend it may reply 200 with an empty token
            // list. Fall through to the legacy /{chainId}/... endpoint on EVM
            // so users don't suddenly see only the native token.
            final isEmptyOnEvm =
                result != null &&
                result.tokens.isEmpty &&
                !isLastUrl &&
                NetworkKey.familyOf(resolvedNetworkKey) == ChainFamily.evm;
            if (isEmptyOnEvm) {
              continue;
            }
            _metrics.recordDiscoveryCall(
              success: true,
              usedFallback: result?.source != 'alchemy',
            );
            return result;
          }

          if (!isLastUrl) {
            continue;
          }

          // Non-200 response
          breaker.recordFailure(_circuitBreakerMaxBackoff);
          _metrics.recordEndpointFailure('discovery_$base');
          _backendDiscoveryBackoffUntil[base] = DateTime.now().add(
            _calculateBackoffWithJitter(breaker.failureCount),
          );
        } catch (e) {
          if (!isLastUrl) {
            debugPrint('Canonical backend discovery failed for $url: $e');
            if (e is TimeoutException) {
              breaker.recordFailure(_circuitBreakerMaxBackoff);
              _metrics.recordEndpointFailure('discovery_$base');
              _backendDiscoveryBackoffUntil[base] = DateTime.now().add(
                _calculateBackoffWithJitter(breaker.failureCount),
              );
              break;
            }
            continue;
          }
          debugPrint('Backend discovery failed for $base: $e');
          breaker.recordFailure(_circuitBreakerMaxBackoff);
          _metrics.recordEndpointFailure('discovery_$base');
          _backendDiscoveryBackoffUntil[base] = DateTime.now().add(
            _calculateBackoffWithJitter(breaker.failureCount),
          );
        }
      }
    }

    _metrics.recordDiscoveryCall(success: false, usedFallback: false);
    return null;
  }

  @visibleForTesting
  List<Uri> walletTokenDiscoveryUrisForTest(
    String normalizedBase,
    int chainId,
    String walletAddress,
  ) {
    return _walletTokenDiscoveryUris(
      normalizedBase,
      NetworkKey.evm(chainId),
      chainId,
      walletAddress,
    );
  }

  List<Uri> _walletTokenDiscoveryUris(
    String normalizedBase,
    String networkKey,
    int chainId,
    String walletAddress,
  ) {
    final encodedNetworkKey = Uri.encodeComponent(networkKey);
    final uris = [
      Uri.parse(
        '$normalizedBase/networks/$encodedNetworkKey/wallet-tokens/$walletAddress',
      ),
    ];
    // For EVM, also try the legacy numeric chainId path as a fallback.
    if (NetworkKey.familyOf(networkKey) == ChainFamily.evm) {
      uris.add(
        Uri.parse('$normalizedBase/$chainId/wallet-tokens/$walletAddress'),
      );
    }
    return uris;
  }

  @visibleForTesting
  List<Token>? parseBackendDiscoveredTokensForTest(String body) {
    return _parseBackendDiscoveredTokens(body)?.tokens;
  }

  @visibleForTesting
  static List<Token> preserveMissingTokensOnPartial(
    List<Token> observed,
    List<Token> previous, {
    bool? nativeObserved,
    bool? splObserved,
  }) {
    final observedKeys = observed.map(_balanceIdentity).toSet();
    return [
      ...observed,
      for (final token in previous)
        if (!observedKeys.contains(_balanceIdentity(token)) &&
            (token.contractAddress == null
                ? nativeObserved != true
                : splObserved != true))
          token,
    ];
  }

  static String _balanceIdentity(Token token) =>
      '${token.networkKey?.trim().toLowerCase() ?? ''}:${token.contractAddress?.trim() ?? '<native>'}';

  _BackendWalletTokensResponse? _parseBackendDiscoveredTokens(String body) {
    try {
      final data = jsonDecode(body) as Map<String, dynamic>;
      final list = data['tokens'] as List<dynamic>? ?? [];
      final discovery = data['discovery'] as Map<String, dynamic>? ?? const {};
      final snapshot = data['snapshot'] as Map<String, dynamic>? ?? const {};
      final payloadNetworkKey =
          _asTrimmedString(data['networkKey']) ??
          NetworkKey.evm(_toInt(data['chainId']) ?? _activeChain.chainId);

      if (!NetworkKey.isLegacyEntry(data, fallback: payloadNetworkKey)) {
        return null;
      }
      final entries = list.map(_asMap).whereType<Map<String, dynamic>>();
      final tokens = entries.where((e) {
        return NetworkKey.isLegacyEntry(e, fallback: payloadNetworkKey);
      }).map((e) {
        final contractAddress = _asTrimmedString(e['contractAddress']);
        final entryNetworkKey =
            _asTrimmedString(e['networkKey']) ?? payloadNetworkKey;
        final isActiveNativeToken =
            contractAddress == null && entryNetworkKey == activeNetworkKey;
        final defaultStandard = switch (NetworkKey.familyOf(entryNetworkKey)) {
          ChainFamily.stellar => throw UnsupportedError(
            'Use the Stellar wallet flow',
          ),
          ChainFamily.bitcoin =>
            contractAddress == null
                ? 'native'
                : throw UnsupportedError(
                    'Bitcoin custom tokens are unavailable.',
                  ),
          ChainFamily.solana => contractAddress == null ? 'native' : 'spl',
          ChainFamily.tron => contractAddress == null ? 'native' : 'trc20',
          ChainFamily.evm => contractAddress == null ? 'native' : 'erc20',
        };
        final tokenStandard = TokenStandardCodec.fromWireValue(
          _asTrimmedString(e['tokenStandard']) ?? defaultStandard,
        );
        return Token(
          // The backend only receives a chain ID, so the locally stored chain
          // definition is authoritative for user-added network metadata.
          symbol: isActiveNativeToken
              ? activeNetworkSymbol
              : e['symbol']?.toString() ?? '',
          name: isActiveNativeToken
              ? activeNetworkName
              : e['name']?.toString() ?? '',
          contractAddress: contractAddress,
          balance: _toDouble(e['balance']),
          valueUsd: _toDouble(e['valueUsd']),
          priceUsd: _toDouble(e['priceUsd']),
          priceStatus:
              _asTrimmedString(e['priceStatus']) ??
              _asTrimmedString(e['price_status']) ??
              (_toDouble(e['priceUsd']) > 0 ? 'found' : 'price_unavailable'),
          priceUpdatedAt: _parseProviderTimestamp(
            e['priceUpdatedAt'] ?? e['priceObservedAt'],
          ),
          changePercent24h: _toDouble(e['changePercent24h']),
          decimals: _toInt(e['decimals']) ?? 18,
          imageUrl: isActiveNativeToken
              ? activeNetworkLogoUrl
              : _asTrimmedString(e['imageUrl']),
          coinGeckoId: isActiveNativeToken
              ? activeNetworkCoinGeckoId
              : _coinGeckoIdOrKnown(
                  _asTrimmedString(e['coinGeckoId']),
                  contractAddress,
                  entryNetworkKey,
                ),
          isCertified: e['isCertified'] == true,
          // PATCH: Preserve backend price source for DEX badges.
          priceSource:
              _asTrimmedString(e['priceSource']) ??
              _asTrimmedString(e['price_source']) ??
              'Unknown',
          // PATCH: Preserve backend DEX liquidity estimate when supplied.
          liquidityUsd: _nullableDouble(
            e['liquidityUsd'] ?? e['liquidity_usd'],
          ),
          // PATCH: Preserve backend DEX-only marker when supplied.
          isDexOnly: e['isDexOnly'] == true || e['is_dex_only'] == true,
          networkKey: entryNetworkKey,
          tokenStandard: tokenStandard,
        );
      }).toList();

      final expectedCount = _toInt(discovery['tokenCount']) ?? tokens.length;
      if (expectedCount != tokens.length) {
        _metrics.recordTokenMismatch();
      }

      return _BackendWalletTokensResponse(
        tokens: tokens,
        source: (discovery['source'] as String?)?.trim().isNotEmpty == true
            ? (discovery['source'] as String)
            : 'unknown',
        partialFailure:
            discovery['partialFailure'] == true ||
            discovery['completeness'] == 'partial' ||
            snapshot['completeness'] == 'partial' ||
            snapshot['isStale'] == true,
        nativeObserved: discovery['nativeObserved'] as bool?,
        splObserved: discovery['splObserved'] as bool?,
        tokenCount: expectedCount,
        message: (discovery['message'] as String?)?.trim(),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _refreshTrackedTokenPrices() async {
    final trackedIds = _effectiveTrackedPriceIds;
    if (_isLivePriceTicking || trackedIds.isEmpty || _walletTokens.isEmpty) {
      return;
    }

    _isLivePriceTicking = true;
    final startTime = DateTime.now();

    try {
      final prices = await getTokenPrices(trackedIds.toList());
      if (prices.isEmpty) return;

      bool changed = false;
      final updated = _walletTokens.map((token) {
        final id = token.coinGeckoId;
        if (id == null || id.isEmpty) return token;

        final nextPrice = prices[id];
        if (nextPrice == null || nextPrice <= 0) return token;

        final nextChange = prices['${id}_change'] ?? token.changePercent24h;
        if (!shouldApplyLivePriceUpdate(
          currentPrice: token.priceUsd,
          nextPrice: nextPrice,
          currentChange: token.changePercent24h,
          nextChange: nextChange,
        )) {
          return token;
        }
        changed = true;
        return token.copyWith(
          valueUsd: token.balance * nextPrice,
          priceUsd: nextPrice,
          priceStatus: 'found',
          priceUpdatedAt: DateTime.now(),
          changePercent24h: nextChange,
        );
      }).toList();

      if (changed) {
        _walletTokens = updated;
        notifyListeners();
      }

      // Record latency metric
      final latency = DateTime.now().difference(startTime);
      _metrics.recordPriceRefresh(latency: latency);
    } catch (_) {
      // Keep existing prices when realtime refresh fails.
    } finally {
      _isLivePriceTicking = false;
    }
  }

  void _stopLivePriceTimer() {
    _livePriceTimer?.cancel();
    _livePriceTimer = null;
    _livePriceInitialDelayTimer?.cancel();
    _livePriceInitialDelayTimer = null;
  }

  Set<String> get _effectiveTrackedPriceIds {
    final merged = <String>{};
    for (final ids in _trackedPriceIdsByScope.values) {
      merged.addAll(ids);
    }
    return merged;
  }

  void _reconfigureLivePriceTimer() {
    final trackedIds = _effectiveTrackedPriceIds;
    if (trackedIds.isEmpty) {
      _stopLivePriceTimer();
      return;
    }

    final interval = _livePriceIntervalsByScope.values.isEmpty
        ? const Duration(minutes: 1)
        : _livePriceIntervalsByScope.values.reduce((a, b) => a <= b ? a : b);

    _livePriceInterval = interval;
    _livePriceTimer?.cancel();
    _livePriceInitialDelayTimer?.cancel();

    final jitter = _getJitter();
    _livePriceInitialDelayTimer = Timer(jitter, () {
      _livePriceInitialDelayTimer = null;
      if (_effectiveTrackedPriceIds.isNotEmpty) {
        unawaited(_refreshTrackedTokenPrices());
      }
    });

    _livePriceTimer = Timer.periodic(_livePriceInterval, (_) {
      unawaited(_refreshTrackedTokenPrices());
    });
  }

  // ─── HELPERS ─────────────────────────────────────

  Future<void> _loadCustomTokens() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_keyCustomTokens);
      if (jsonStr == null) return;
      final data = jsonDecode(jsonStr) as Map<String, dynamic>;
      var changed = false;
      data.forEach((k, v) {
        final chainId = int.tryParse(k);
        if (chainId != null) {
          final tokens = (v as List)
              .whereType<Map>()
              .where((e) => NetworkKey.isLegacyEntry(e))
              .map(
                (e) => CustomTokenDefinition.fromJson(
                  Map<String, dynamic>.from(e),
                ),
              )
              .map((token) {
                final normalized = _normalizeCustomTokenDefinition(
                  token,
                  chainId,
                );
                if (normalized.networkKey != token.networkKey ||
                    normalized.tokenStandard != token.tokenStandard) {
                  changed = true;
                }
                return normalized;
              })
              .toList();
          _customTokens[chainId] = tokens;
        }
      });
      if (changed) {
        unawaited(_saveCustomTokens());
      }
    } catch (e) {
      debugPrint('Error loading custom tokens: $e');
    }
  }

  Future<void> _saveCustomTokens() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = _customTokens.map(
        (k, v) => MapEntry(k.toString(), v.map((t) => t.toJson()).toList()),
      );
      await prefs.setString(_keyCustomTokens, jsonEncode(data));
    } catch (e) {
      debugPrint('Error saving custom tokens: $e');
    }
  }

  Future<bool> addCustomToken({
    required int chainId,
    required CustomTokenDefinition token,
  }) async {
    final scopedToken = _normalizeCustomTokenDefinition(token, chainId);
    if (_tokenAddressLooksForeignForNetwork(
      scopedToken.address,
      scopedToken.networkKey ?? _networkKeyForTokenStorageChainId(chainId),
    )) {
      return false;
    }
    final list = _customTokens.putIfAbsent(chainId, () => []);
    if (list.any(
      (t) => t.address.toLowerCase() == scopedToken.address.toLowerCase(),
    )) {
      return false;
    }
    list.add(scopedToken);
    await _saveCustomTokens();
    _applyCustomTokenMutationToLocalState(chainId, addedToken: scopedToken);
    unawaited(_syncWalletTokenSnapshotsForChain(chainId));
    notifyListeners();
    return true;
  }

  CustomTokenDefinition _normalizeCustomTokenDefinition(
    CustomTokenDefinition token,
    int chainId,
  ) {
    final networkKey = token.networkKey?.trim().isNotEmpty == true
        ? token.networkKey!.trim()
        : _networkKeyForTokenStorageChainId(chainId);
    final family = NetworkKey.familyOf(networkKey);
    final tokenStandard = switch (family) {
      ChainFamily.bitcoin || ChainFamily.stellar => throw UnsupportedError(
        'This network is unavailable for this operation.',
      ),
      ChainFamily.solana =>
        token.tokenStandard == TokenStandard.erc20
            ? TokenStandard.spl
            : token.tokenStandard,
      ChainFamily.tron =>
        token.tokenStandard == TokenStandard.erc20
            ? TokenStandard.trc20
            : token.tokenStandard,
      ChainFamily.evm => token.tokenStandard,
    };
    return CustomTokenDefinition(
      symbol: token.symbol,
      name: token.name,
      address: token.address,
      decimals: token.decimals,
      coinGeckoId: token.coinGeckoId,
      imageUrl: token.imageUrl,
      networkKey: networkKey,
      tokenStandard: tokenStandard,
      isCertified: token.isCertified,
    );
  }

  String _networkKeyForTokenStorageChainId(int chainId) {
    if (chainId == BitcoinLegacyUiIds.mainnet ||
        chainId == BitcoinLegacyUiIds.testnet4) {
      return BitcoinLegacyUiIds.networkKey(chainId);
    }
    return switch (chainId) {
      -501 => NetworkKey.solana('mainnet'),
      -195 => NetworkKey.tron('mainnet'),
      _ => NetworkKey.evm(chainId),
    };
  }

  Future<void> removeCustomToken(int chainId, String address) async {
    final list = _customTokens[chainId];
    if (list == null) return;
    list.removeWhere((t) => t.address.toLowerCase() == address.toLowerCase());
    await _saveCustomTokens();
    _applyCustomTokenMutationToLocalState(chainId, removedAddress: address);
    unawaited(_syncWalletTokenSnapshotsForChain(chainId));
    notifyListeners();
  }

  void _applyCustomTokenMutationToLocalState(
    int chainId, {
    CustomTokenDefinition? addedToken,
    String? removedAddress,
  }) {
    if (addedToken == null &&
        (removedAddress == null || removedAddress.trim().isEmpty)) {
      return;
    }

    final now = DateTime.now();
    final updatedCacheEntries = <String, _WalletTokensCacheEntry>{};
    for (final entry in _walletTokensCache.entries) {
      if (!entry.key.startsWith('$chainId:')) {
        continue;
      }

      var nextTokens = List<Token>.from(entry.value.tokens);
      if (addedToken != null) {
        nextTokens = _upsertCustomTokenIntoList(nextTokens, addedToken);
      }
      if (removedAddress != null && removedAddress.trim().isNotEmpty) {
        nextTokens = _removeCustomTokenFromList(nextTokens, removedAddress);
      }

      updatedCacheEntries[entry.key] = _WalletTokensCacheEntry(
        tokens: nextTokens,
        fetchedAt: now,
        source: entry.value.source,
        isStale: entry.value.isStale,
        message: entry.value.message,
      );
    }

    if (updatedCacheEntries.isNotEmpty) {
      _walletTokensCache.addAll(updatedCacheEntries);
    }

    final updatedStates = <String, WalletTokenState>{};
    for (final entry in _walletTokenStates.entries) {
      if (!entry.key.startsWith('$chainId:')) {
        continue;
      }

      var nextTokens = List<Token>.from(entry.value.tokens);
      if (addedToken != null) {
        nextTokens = _upsertCustomTokenIntoList(nextTokens, addedToken);
      }
      if (removedAddress != null && removedAddress.trim().isNotEmpty) {
        nextTokens = _removeCustomTokenFromList(nextTokens, removedAddress);
      }

      updatedStates[entry.key] = entry.value.copyWith(
        tokens: nextTokens,
        lastUpdatedAt: now,
      );
    }

    if (updatedStates.isNotEmpty) {
      _walletTokenStates.addAll(updatedStates);
    }

    if (_customTokenChainKey != chainId) {
      return;
    }

    var currentTokens = _walletTokens.isNotEmpty
        ? List<Token>.from(_walletTokens)
        : List<Token>.from(tokens);
    if (addedToken != null) {
      currentTokens = _upsertCustomTokenIntoList(currentTokens, addedToken);
    }
    if (removedAddress != null && removedAddress.trim().isNotEmpty) {
      currentTokens = _removeCustomTokenFromList(currentTokens, removedAddress);
    }
    _walletTokens = currentTokens;
  }

  Future<void> _syncWalletTokenSnapshotsForChain(int chainId) async {
    for (final entry in _walletTokenStates.entries) {
      if (!entry.key.startsWith('$chainId:')) {
        continue;
      }
      final separatorIndex = entry.key.indexOf(':');
      if (separatorIndex <= 0 || separatorIndex >= entry.key.length - 1) {
        continue;
      }
      final walletAddress = entry.key.substring(separatorIndex + 1);
      await _syncHomeSnapshotForWallet(
        walletAddress,
        chainId,
        entry.value.tokens,
      );
    }
  }

  List<Token> _upsertCustomTokenIntoList(
    List<Token> source,
    CustomTokenDefinition token,
  ) {
    final normalizedAddress = token.address.toLowerCase();
    if (source.any(
      (existing) =>
          (existing.contractAddress ?? '').toLowerCase() == normalizedAddress,
    )) {
      return List<Token>.from(source);
    }

    final next = List<Token>.from(source);
    next.add(
      Token(
        symbol: token.symbol,
        name: token.name,
        contractAddress: token.address,
        balance: 0,
        valueUsd: 0,
        priceUsd: 0,
        changePercent24h: 0,
        decimals: token.decimals,
        imageUrl: token.imageUrl,
        coinGeckoId: token.coinGeckoId,
        isCertified: token.isCertified,
        networkKey: token.networkKey ?? activeNetworkKey,
        tokenStandard: token.tokenStandard,
      ),
    );
    return next;
  }

  List<Token> _removeCustomTokenFromList(List<Token> source, String address) {
    final normalizedAddress = address.toLowerCase();
    return source.where((token) {
      final contractAddress = (token.contractAddress ?? '').toLowerCase();
      if (contractAddress != normalizedAddress) {
        return true;
      }
      return token.balance > 0;
    }).toList();
  }

  String? _coinGeckoIdOrKnown(
    String? rawId,
    String? contractAddress,
    String? networkKey,
  ) {
    final trimmed = rawId?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    return BlockchainCatalog.knownCoinGeckoId(
      NetworkKey.evmChainIdOf(networkKey),
      contractAddress,
    );
  }

  List<Map<String, String>> _getWellKnownTokens(
    int chainId, {
    String? networkKey,
  }) {
    final key = networkKey ?? NetworkKey.evm(chainId);
    final family = NetworkKey.familyOf(key);

    if (family == ChainFamily.solana) {
      return [
        {
          'symbol': 'USDC',
          'name': 'USD Coin',
          'address': 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v',
          'decimals': '6',
          'coinGeckoId': 'usd-coin',
          'isCertified': 'true',
        },
        {
          'symbol': 'USDT',
          'name': 'Tether',
          'address': 'Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB',
          'decimals': '6',
          'coinGeckoId': 'tether',
          'isCertified': 'true',
        },
      ];
    }

    if (family == ChainFamily.tron) {
      return [
        {
          'symbol': 'USDT',
          'name': 'Tether',
          'address': 'TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t',
          'decimals': '6',
          'coinGeckoId': 'tether',
          'isCertified': 'true',
        },
        {
          'symbol': 'USDC',
          'name': 'USD Coin',
          'address': 'TEkxiTehnzSmSe2XqrBj4w32RUN966rdz8',
          'decimals': '6',
          'coinGeckoId': 'usd-coin',
          'isCertified': 'true',
        },
      ];
    }

    final List<Map<String, String>> tokens = [];
    if (chainId == 1) {
      tokens.addAll([
        {
          'symbol': 'USDC',
          'name': 'USD Coin',
          'address': '0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48',
          'decimals': '6',
          'coinGeckoId': 'usd-coin',
          'imageUrl': 'https://cryptologos.cc/logos/usd-coin-usdc-logo.png',
          'isCertified': 'true',
        },
        {
          'symbol': 'USDT',
          'name': 'Tether',
          'address': '0xdAC17F958D2ee523a2206206994597C13D831ec7',
          'decimals': '6',
          'coinGeckoId': 'tether',
          'imageUrl': 'https://cryptologos.cc/logos/tether-usdt-logo.png',
          'isCertified': 'true',
        },
      ]);
    }
    if (chainId == 56) {
      tokens.addAll([
        {
          'symbol': 'USDT',
          'name': 'Tether',
          'address': '0x55d398326f99059fF775485246999027B3197955',
          'decimals': '18',
          'coinGeckoId': 'tether',
          'isCertified': 'true',
        },
        {
          'symbol': 'USDC',
          'name': 'USD Coin',
          'address': '0x8aC76a51cc950d9822D68b83fE1Ad97B32Cd580d',
          'decimals': '18',
          'coinGeckoId': 'usd-coin',
          'isCertified': 'true',
        },
      ]);
    }
    if (chainId == 137) {
      tokens.addAll([
        {
          'symbol': 'USDC',
          'name': 'USD Coin',
          'address': '0x3c499c542cef5e3811e1192ce70d8cc03d5c3359',
          'decimals': '6',
          'coinGeckoId': 'usd-coin',
          'isCertified': 'true',
        },
        {
          'symbol': 'USDT',
          'name': 'Tether',
          'address': '0xc2132D05D31c914a87C6611C10748AaCB58e8F',
          'decimals': '6',
          'coinGeckoId': 'tether',
          'isCertified': 'true',
        },
      ]);
    }
    if (chainId == 8453) {
      tokens.addAll([
        {
          'symbol': 'USDC',
          'name': 'USD Coin',
          'address': '0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913',
          'decimals': '6',
          'coinGeckoId': 'usd-coin',
          'isCertified': 'true',
        },
        {
          'symbol': 'USDT',
          'name': 'Tether',
          'address': '0xfde4C96c8593536E31F229EA8f37b2ADa2699bb2',
          'decimals': '6',
          'coinGeckoId': 'tether',
          'isCertified': 'true',
        },
      ]);
    }
    if (chainId == 42161) {
      tokens.addAll([
        {
          'symbol': 'USDC',
          'name': 'USD Coin',
          'address': '0xaf88d065e77c8cC2239327C5EDb3A432268e5831',
          'decimals': '6',
          'coinGeckoId': 'usd-coin',
          'isCertified': 'true',
        },
        {
          'symbol': 'USDT',
          'name': 'Tether',
          'address': '0xFd086bC7CD5C481DCC9C85ebE478A1C0b69FCbb9',
          'decimals': '6',
          'coinGeckoId': 'tether',
          'isCertified': 'true',
        },
      ]);
    }
    return tokens;
  }

  EvmChain _normalizeCustomChain(EvmChain chain) {
    final inferredCoinId =
        (chain.coinGeckoId == null || chain.coinGeckoId!.isEmpty)
        ? BlockchainCatalog.inferCoinGeckoIdFromSymbol(chain.symbol)
        : chain.coinGeckoId;
    final inferredLogo = (chain.logoUrl == null || chain.logoUrl!.isEmpty)
        ? BlockchainCatalog.defaultChainLogoUrl(chain.chainId)
        : chain.logoUrl;
    return EvmChain(
      name: chain.name,
      symbol: chain.symbol,
      chainId: chain.chainId,
      rpcUrl: chain.rpcUrl,
      coinGeckoId: inferredCoinId,
      explorerUrl: chain.explorerUrl,
      logoUrl: inferredLogo,
      isCustom: chain.isCustom,
    );
  }

  Future<void> _syncNetworkSettingsToBackend() async {
    try {
      final walletAddress = await _storageService.getWalletAddress();
      if (walletAddress == null || walletAddress.isEmpty) return;
      // Use the override key when on Solana/Tron, otherwise use the EVM chain key.
      final selectedNetworkKey = _activeNetworkKeyOverride.isNotEmpty
          ? _activeNetworkKeyOverride
          : _activeChain.networkKey;
      final payload = {
        'walletAddress': walletAddress,
        'selectedChainId': _activeChain.chainId,
        'selectedNetworkKey': selectedNetworkKey,
        'customNetworks': _customChains.map((c) => c.toJson()).toList(),
      };
      await _walletBackendAuthService
          .sendAuthorized(
            walletAddress,
            (headers) => _httpClientService.sendWithRetry(
              () => _httpClientService.client.post(
                AppEnvironment.settings('/networks'),
                headers: headers,
                body: jsonEncode(payload),
              ),
            ),
            {'Content-Type': 'application/json'},
          )
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      // best effort sync
    }
  }

  Future<void> _hydrateNetworkSettingsFromBackend() async {
    try {
      final walletAddress = await _storageService.getWalletAddress();
      if (walletAddress == null || walletAddress.isEmpty) return;
      final encoded = Uri.encodeComponent(walletAddress);
      final response = await _walletBackendAuthService
          .sendAuthorized(
            walletAddress,
            (headers) => _httpClientService.sendWithRetry(
              () => _httpClientService.client.get(
                AppEnvironment.settings('/networks/$encoded'),
                headers: headers,
              ),
            ),
            const {},
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final custom = data['customNetworks'] as List<dynamic>? ?? const [];
      final selectedNetworkKey = data['selectedNetworkKey']?.toString();
      final selected =
          NetworkKey.evmChainIdOf(selectedNetworkKey) ??
          _toInt(data['selectedChainId']);

      final parsedCustom = custom
          .whereType<Map<String, dynamic>>()
          .where(EvmChain.isEvmEntry)
          .map(EvmChain.fromJson)
          .map(_normalizeCustomChain)
          .where((c) => c.isCustom)
          .toList();

      if (parsedCustom.isNotEmpty) {
        _customChains = parsedCustom;
        await _saveCustomChains();
      }

      if (selected != null) {
        _activeChain = allChains.firstWhere(
          (c) => c.chainId == selected,
          orElse: () => _activeChain,
        );
        await _saveActiveChain();
      }
    } catch (_) {
      // keep local settings on backend errors
    }
  }

  double _toDouble(dynamic v) {
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v) ?? 0;
    return 0;
  }

  String? _asTrimmedString(dynamic v) {
    final text = v?.toString().trim();
    if (text == null || text.isEmpty || text.toLowerCase() == 'null') {
      return null;
    }
    return text;
  }

  double? _nullableDouble(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v);
    return null;
  }

  DateTime? _parseProviderTimestamp(dynamic value) {
    if (value is num) {
      return DateTime.fromMillisecondsSinceEpoch(
        value.toInt() * 1000,
        isUtc: true,
      );
    }
    if (value is String) {
      return DateTime.tryParse(value);
    }
    return null;
  }

  int? _toInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }

  double _scaledBigIntToDouble(BigInt value, int decimals) {
    if (value == BigInt.zero) return 0.0;
    final negative = value.isNegative;
    final abs = value.abs().toString();
    if (decimals <= 0) {
      return double.tryParse('${negative ? '-' : ''}$abs') ?? 0.0;
    }
    if (abs.length <= decimals) {
      final frac = abs.padLeft(decimals, '0').substring(0, min(decimals, 12));
      final s = '${negative ? '-' : ''}0.$frac';
      return double.tryParse(s) ?? 0.0;
    }
    final intPart = abs.substring(0, abs.length - decimals);
    final fracRaw = abs.substring(abs.length - decimals);
    final frac = fracRaw.substring(0, min(fracRaw.length, 12));
    final s = frac.isEmpty
        ? '${negative ? '-' : ''}$intPart'
        : '${negative ? '-' : ''}$intPart.$frac';
    return double.tryParse(s) ?? 0.0;
  }

  String _padAddress(String addr) => addr.startsWith('0x')
      ? addr.substring(2).padLeft(64, '0')
      : addr.padLeft(64, '0');

  // Necessary for backward compatibility with some screens
  Future<String?> sendRawTransaction(String signedTxHex) async {
    final res = await _rpcCall('eth_sendRawTransaction', [signedTxHex]);
    return res as String?;
  }

  @override
  void dispose() {
    _stopLivePriceTimer();
    super.dispose();
  }
}

class _WalletTokensCacheEntry {
  final List<Token> tokens;
  final DateTime fetchedAt;
  final String source;
  final bool isStale;
  final String? message;

  const _WalletTokensCacheEntry({
    required this.tokens,
    required this.fetchedAt,
    this.source = 'cache',
    this.isStale = false,
    this.message,
  });
}

class WalletTokenState {
  final List<Token> tokens;
  final String source;
  final bool isLoading;
  final bool isStale;
  final DateTime? lastUpdatedAt;
  final String? message;

  const WalletTokenState({
    required this.tokens,
    required this.source,
    required this.isLoading,
    required this.isStale,
    this.lastUpdatedAt,
    this.message,
  });

  WalletTokenState copyWith({
    List<Token>? tokens,
    String? source,
    bool? isLoading,
    bool? isStale,
    DateTime? lastUpdatedAt,
    String? message,
  }) {
    return WalletTokenState(
      tokens: tokens ?? this.tokens,
      source: source ?? this.source,
      isLoading: isLoading ?? this.isLoading,
      isStale: isStale ?? this.isStale,
      lastUpdatedAt: lastUpdatedAt ?? this.lastUpdatedAt,
      message: message ?? this.message,
    );
  }
}

class _BackendWalletTokensResponse {
  final List<Token> tokens;
  final String source;
  final bool partialFailure;
  final bool? nativeObserved;
  final bool? splObserved;
  final int tokenCount;
  final String? message;

  const _BackendWalletTokensResponse({
    required this.tokens,
    required this.source,
    required this.partialFailure,
    this.nativeObserved,
    this.splObserved,
    required this.tokenCount,
    this.message,
  });
}
