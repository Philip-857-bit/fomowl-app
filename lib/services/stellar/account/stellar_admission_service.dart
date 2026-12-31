import '../../../config/app_environment.dart';
import '../../../models/stellar/network.dart';
import '../../../models/wallet_account.dart';
import '../../bitcoin/bitcoin_rollout_service.dart';
import '../../runtime_config_service.dart';
import 'stellar_public_store.dart';
import 'stellar_rollout_policy.dart';

/// One instance per unlocked wallet session. Disposing or changing policy
/// invalidates pending capability reads and reconciliation completions.
class StellarAdmissionService {
  final RuntimeConfigService _runtime;
  final WalletAccount _wallet;
  final StellarPublicStore _public;
  final DateTime Function() _now;
  final bool _nonProduction;
  final _capabilities = <StellarNetwork, StellarCapability>{};
  final _reconciled = <StellarNetwork>{};
  final _probes = <StellarNetwork, Object>{};
  final _runs = <StellarNetwork, Object>{};
  bool _disposed = false;
  RuntimePolicySnapshot? _previous;

  StellarAdmissionService(
    this._runtime,
    this._wallet,
    this._public, {
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now,
       _nonProduction =
           AppEnvironment.isStagingBackend ||
           BitcoinRolloutPolicy.buildAudience !=
               BitcoinBuildAudience.production {
    _policyChanged();
    _runtime.addListener(_policyChanged);
  }

  void _policyChanged() {
    final current = _runtime.stellarPolicy?.policy;
    if (current == _previous) return;
    _previous = current;
    _invalidate();
  }

  void _invalidate() {
    _probes.clear();
    _runs.clear();
    _reconciled.clear();
    _capabilities.clear();
  }

  void dispose() {
    _disposed = true;
    _runtime.removeListener(_policyChanged);
    _invalidate();
  }

  bool get _eligible =>
      !_disposed &&
      (_wallet.origin == WalletOrigin.derived || _wallet.isStandaloneStellar) &&
      _wallet.address.trim().isNotEmpty;

  bool _visible(StellarNetwork network) =>
      _eligible &&
      StellarRolloutPolicy.visibleNetwork(
        _runtime.stellarPolicy?.policy ?? const RuntimePolicySnapshot(),
        network,
        nonProduction: _nonProduction,
      );

  Future<StellarPublicAccount?> offlineAccount(StellarNetwork network) async {
    bool displayAllowed() {
      final policy = _runtime.stellarPolicy?.policy;
      return _visible(network) &&
          (policy == null ||
              (policy.stellarEnabled && !policy.stellarEmergencyShutdown));
    }

    if (!displayAllowed()) return null;
    final record = await _public.read(_wallet.address, network);
    final expectedIndex = _wallet.isStandaloneStellar
        ? 0
        : _wallet.derivationIndex;
    return displayAllowed() && record?.index == expectedIndex ? record : null;
  }

  bool mayProbe(StellarNetwork network) {
    final snapshot = _runtime.stellarPolicy;
    return _eligible &&
        snapshot != null &&
        StellarRolloutPolicy.mayProbe(
          snapshot.policy,
          network,
          nonProduction: _nonProduction,
          now: _now(),
          checkedAt: snapshot.checkedAt,
        );
  }

  /// The transport is supplied by the gateway client. Never send a wallet
  /// identity to the public capabilities endpoint.
  Future<bool> checkAvailability(
    StellarNetwork network,
    Future<StellarCapability> Function(StellarNetwork) fetch,
  ) async {
    if (!mayProbe(network)) return false;
    final start = _probes[network] = Object();
    _capabilities.remove(network);
    try {
      final result = await fetch(network);
      if (start != _probes[network] ||
          !mayProbe(network) ||
          result.network != network) {
        return false;
      }
      _capabilities[network] = result;
      return isAdmitted(network);
    } on Exception {
      return false;
    }
  }

  bool isAdmitted(StellarNetwork network) {
    final snapshot = _runtime.stellarPolicy;
    return _eligible &&
        snapshot != null &&
        StellarRolloutPolicy.admits(
          snapshot.policy,
          network,
          nonProduction: _nonProduction,
          now: _now(),
          checkedAt: snapshot.checkedAt,
          capability: _capabilities[network],
        );
  }

  bool canReconcile(StellarNetwork network) {
    final policy = _runtime.stellarPolicy?.policy;
    return policy != null &&
        _visible(network) &&
        !policy.stellarEmergencyShutdown;
  }

  /// Reconciliation is read-only even while transfers or Stellar are disabled.
  /// A fresh session also runs this check, covering a shutdown across restarts.
  Future<bool> reconcile(
    StellarNetwork network,
    Future<bool> Function() reconcileJournal,
  ) async {
    if (!canReconcile(network)) return false;
    final start = _runs[network] = Object();
    _reconciled.remove(network);
    if (!await reconcileJournal() ||
        start != _runs[network] ||
        !canReconcile(network)) {
      return false;
    }
    _reconciled.add(network);
    return true;
  }

  bool matchesWallet(String address) =>
      _eligible && _wallet.address.toLowerCase() == address.toLowerCase();

  bool canTransact(StellarNetwork network) {
    final policy = _runtime.stellarPolicy?.policy;
    return policy != null &&
        policy.transfersEnabled &&
        policy.maintenanceMode == 'off' &&
        isAdmitted(network) &&
        _reconciled.contains(network);
  }

  /// Runtime gate for external Stellar signing flows (WalletConnect, Discover,
  /// Soroswap, SDEX, and mini-app transfers). Fails closed when policy is
  /// missing, stale, disabled, shut down, or testnet is disallowed.
  static bool canSignExternal(
    StellarNetwork network, {
    RuntimeConfigService? runtime,
    DateTime? now,
    bool? nonProduction,
  }) {
    final service = runtime ?? RuntimeConfigService.instance;
    final snapshot = service.stellarPolicy;
    if (snapshot == null) return false;
    if (!snapshot.policy.transfersEnabled ||
        snapshot.policy.maintenanceMode != 'off') {
      return false;
    }
    return StellarRolloutPolicy.mayProbe(
      snapshot.policy,
      network,
      nonProduction:
          nonProduction ??
          BitcoinRolloutPolicy.buildAudience != BitcoinBuildAudience.production,
      now: now ?? DateTime.now(),
      checkedAt: snapshot.checkedAt,
    );
  }
}
