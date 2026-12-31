import 'package:shared_preferences/shared_preferences.dart';
import '../../models/chain.dart';
import '../../models/stellar/network.dart';

/// Isolated Stellar view selection and wallet-mode state for
/// [BlockchainService], kept separate from legacy `active_network_key`.
class BlockchainStellarViewState {
  static const _keyStellarEnabled = 'stellar_network_enabled_v1';
  StellarNetwork? _activeStellarViewNetwork;
  bool _activeWalletIsStandaloneStellar = false;
  bool _stellarNetworkEnabled = true;

  StellarNetwork? get activeStellarViewNetwork => _activeStellarViewNetwork;
  bool get activeWalletIsStandaloneStellar => _activeWalletIsStandaloneStellar;
  bool get stellarNetworkEnabled => _stellarNetworkEnabled;

  void loadEnabledFrom(SharedPreferences prefs) {
    _stellarNetworkEnabled = prefs.getBool(_keyStellarEnabled) ?? true;
  }

  Future<void> setEnabled(bool enabled) async {
    _stellarNetworkEnabled = enabled;
    if (!enabled) _activeStellarViewNetwork = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyStellarEnabled, enabled);
    } catch (_) {}
  }

  static bool isStandaloneAddress(String address) =>
      RegExp(r'^G[A-Z2-7]{55}$').hasMatch(address.trim());

  String displayNetworkKey(String fallback) =>
      _activeStellarViewNetwork?.networkKey ?? fallback;

  String displayNetworkName(String fallback) =>
      switch (_activeStellarViewNetwork) {
        StellarNetwork.pubnet => 'Stellar',
        StellarNetwork.testnet => 'Stellar Testnet',
        null => fallback,
      };

  String displayNetworkSymbol(String fallback) =>
      _activeStellarViewNetwork != null ? 'XLM' : fallback;

  String? displayNetworkLogoUrl(String? fallback) =>
      _activeStellarViewNetwork != null
      ? 'assets/images/chains/stellar.svg'
      : fallback;

  bool setViewNetwork(StellarNetwork? network) {
    if (_activeStellarViewNetwork == network) return false;
    _activeStellarViewNetwork = network;
    return true;
  }

  ({
    bool isStandalone,
    String normalizedAddress,
    Set<ChainFamily> normalizedFamilies,
    bool modeChanged,
  })
  resolveContext(String trimmedAddress, Set<ChainFamily> supportedFamilies) {
    final isStandalone = isStandaloneAddress(trimmedAddress);
    final normalizedAddress = isStandalone
        ? trimmedAddress
        : trimmedAddress.toLowerCase();
    final normalizedFamilies = isStandalone
        ? <ChainFamily>{}
        : supportedFamilies.isEmpty
        ? <ChainFamily>{ChainFamily.evm}
        : Set<ChainFamily>.of(supportedFamilies);
    final modeChanged = isStandalone != _activeWalletIsStandaloneStellar;
    return (
      isStandalone: isStandalone,
      normalizedAddress: normalizedAddress,
      normalizedFamilies: normalizedFamilies,
      modeChanged: modeChanged,
    );
  }

  void applyContext({required bool isStandalone, required bool modeChanged}) {
    _activeWalletIsStandaloneStellar = isStandalone;
    if (isStandalone) {
      _activeStellarViewNetwork ??= StellarNetwork.pubnet;
    } else if (modeChanged) {
      _activeStellarViewNetwork = null;
    }
  }
}
