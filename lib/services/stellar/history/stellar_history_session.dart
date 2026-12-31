import '../../../config/app_environment.dart';
import '../../../models/stellar/journal.dart';
import '../../runtime_config_service.dart';
import '../../storage_service.dart';
import '../../wallet_vault_service.dart';
import '../account/stellar_receive_service.dart';
import '../account/stellar_rollout_policy.dart';
import '../../bitcoin/bitcoin_rollout_service.dart';
import '../network/stellar_http_transport.dart';
import '../network/endpoints/meta_client.dart';
import '../submission/journal_store.dart';
import '../submission/journal_state_machine.dart';
import '../submission/reconciliation_service.dart';
import '../submission/relay_scheduler.dart';
import 'stellar_history_service.dart';

/// History can observe journal outcomes, but has no authority to relay.
class StellarHistorySession {
  final ReceiveTarget target;
  final bool Function() current;
  final _generation = WalletVaultService.generation;
  final _visibility = StellarReceiveService();
  late final JournalStore _journal;
  late final StellarHttpTransport _client;
  late final StellarHistoryService _history;
  late final ReconciliationService _observer;
  bool _closed = false;
  StellarCapability? _capability;
  StellarHistorySession(this.target, this.current) {
    final n = target.network;
    _journal = JournalStore(StorageService().stellarAccounts, target.wallet, n);
    _client = StellarHttpTransport(
      target.wallet,
      allowed: (network, op) =>
          network == n &&
          _available &&
          switch (op) {
            'getCapabilities' => true,
            'postTransaction' ||
            'postSequenceLookup' ||
            'postAccountSequence' ||
            'postHistory' => _admitted,
            _ => false,
          },
    );
    _history = StellarHistoryService(
      transport: _client,
      store: _journal,
      network: n,
      accountId: target.address,
    );
    _observer = ReconciliationService.gateway(
      _journal,
      _client,
      () => _admitted ? RelayMode.observeOnly : RelayMode.shutdown,
    );
  }
  bool get active =>
      !_closed &&
      !WalletVaultService.isLocked &&
      _generation == WalletVaultService.generation &&
      _journal.sessionActive &&
      _visibility.current(target, target.wallet) &&
      current();
  bool get _nonProd =>
      AppEnvironment.isStagingBackend ||
      BitcoinRolloutPolicy.buildAudience != BitcoinBuildAudience.production;
  bool get _available {
    final snapshot = RuntimeConfigService.instance.stellarPolicy;
    return active &&
        snapshot != null &&
        StellarRolloutPolicy.mayProbe(
          snapshot.policy,
          target.network,
          nonProduction: _nonProd,
          now: DateTime.now(),
          checkedAt: snapshot.checkedAt,
        );
  }

  bool get _admitted {
    final snapshot = RuntimeConfigService.instance.stellarPolicy;
    return active &&
        snapshot != null &&
        StellarRolloutPolicy.admits(
          snapshot.policy,
          target.network,
          nonProduction: _nonProd,
          now: DateTime.now(),
          checkedAt: snapshot.checkedAt,
          capability: _capability,
        );
  }

  Future<HistoryView> load({bool older = false}) async {
    if (!active) throw StateError('Session closed');
    if (_available && !_admitted) {
      try {
        _capability = await _client.capabilities(target.network);
      } catch (_) {
        _capability = null;
      }
    }
    if (_admitted) {
      try {
        await _observer.poll();
      } catch (_) {
        // The pager reports journal damage separately from remote history.
      }
    }
    if (!active) throw StateError('Session closed');
    return older ? _history.older() : _history.refresh();
  }

  Future<void> markReviewed(JournalIdentity id) async {
    if (!active ||
        id.network != target.network ||
        id.source != target.address) {
      throw StateError('Session closed');
    }
    final entry = (await _journal.snapshot()).active.singleWhere(
      (e) =>
          e.identity.intentId == id.intentId &&
          e.identity.transactionHash == id.transactionHash,
    );
    if (!active) throw StateError('Session closed');
    await _journal.apply(
      entry,
      JournalStateMachine(entry).markReviewed(DateTime.now().toUtc()),
    );
  }

  void dispose() {
    _closed = true;
    _client.dispose();
    _observer.dispose();
    _history.dispose();
    _visibility.dispose();
  }
}
