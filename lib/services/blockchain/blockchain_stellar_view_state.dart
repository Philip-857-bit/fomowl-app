import '../../models/chain.dart';
import '../../models/stellar/network.dart';

/// Isolated Stellar view selection and wallet-mode state for
/// [BlockchainService], kept separate from legacy `active_network_key`.
class BlockchainStellarViewState {
  StellarNetwork? _activeStellarViewNetwork;
  bool _activeWalletIsStandaloneStellar = false;

  StellarNetwork? get activeStellarViewNetwork => _activeStellarViewNetwork;
  bool get activeWalletIsStandaloneStellar => _activeWalletIsStandaloneStellar;

  static bool isStandaloneAddress(String address) =>
      RegExp(r'^G[A-Z2-7]{55}$').hasMatch(address.trim());

  String displayNetworkKey(String fallback) =>
      _activeStellarViewNetwork?.networkKey ?? fallback;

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
