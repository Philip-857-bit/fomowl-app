import 'package:flutter/widgets.dart';
import '../../../models/stellar/account.dart';
import '../../../models/stellar/journal.dart';
import '../../../models/stellar/network.dart';
import '../../../models/stellar/transaction.dart';
import '../../../models/stellar/values.dart';
import '../../runtime_config_service.dart';
import '../../storage_service.dart';
import '../../wallet_vault_service.dart';
import '../account/stellar_admission_service.dart';
import '../account/stellar_receive_service.dart';
import '../assets/stellar_pinned_assets.dart';
import '../network/endpoints/meta_client.dart';
import '../network/stellar_http_transport.dart';
import '../submission/journal_store.dart';
import '../submission/reconciliation_service.dart';
import '../submission/relay_scheduler.dart';
import 'stellar_intent_service.dart';
import 'stellar_memo_policy.dart';
import 'stellar_signing_coordinator.dart';

/// A scoped testnet session. No public-network submission route is enabled.
class StellarTestnetSession {
  final ReceiveTarget target;
  final bool Function() current;
  final _storage = StorageService();
  final _reader = StellarReceiveService();
  final _epoch = WalletVaultService.generation;
  StellarAdmissionService? _policy;
  StellarHttpTransport? _transport;
  ReconciliationService? _scheduler;
  bool _disposed = false;
  StellarTestnetSession(this.target, this.current);
  bool get _active =>
      !_disposed &&
      target.network == StellarNetwork.testnet &&
      !WalletVaultService.isLocked &&
      _epoch == WalletVaultService.generation &&
      _reader.current(target, target.wallet) &&
      current();

  void dispose() {
    _disposed = true;
    _scheduler?.dispose();
    _transport?.dispose();
    _policy?.dispose();
    _reader.dispose();
  }

  Future<JournalIdentity?> addUsdc(
    BuildContext context,
    Future<bool> Function(StellarReview, LedgerParameters) confirm,
  ) async {
    if (!_active || _policy != null) throw StateError('Invalid session');
    final id = target.wallet;
    final network = target.network;
    final accounts = _storage.stellarAccounts;
    final wallet = (await _storage.getWalletAccounts())
        .where((w) => w.address.toLowerCase() == id)
        .firstOrNull;
    if (wallet == null ||
        !_active ||
        (await _storage.getWalletAddress())?.toLowerCase() != id ||
        !_active) {
      throw StateError('Wallet changed');
    }
    final policy = _policy = StellarAdmissionService(
      RuntimeConfigService.instance,
      wallet,
      accounts.publicStore,
    );
    final journal = JournalStore(accounts, id, network);
    RelayMode mode() {
      if (!_active || !policy.canReconcile(network)) return RelayMode.shutdown;
      return policy.canTransact(network)
          ? RelayMode.enabled
          : RelayMode.observeOnly;
    }

    final transport = _transport = StellarHttpTransport(
      id,
      allowed: (n, op) =>
          n == network &&
          _active &&
          switch (op) {
            'getCapabilities' => policy.mayProbe(n),
            'postSubmit' => mode() == RelayMode.enabled,
            'postTransaction' ||
            'postSequenceLookup' ||
            'postAccountSequence' => mode() != RelayMode.shutdown,
            _ => false,
          },
      verify: (n, bytes) async {
        final entry = (await journal.snapshot()).active.singleWhere(
          (e) =>
              e.envelopeXdr == bytes &&
              e.identity.network == n &&
              e.identity.source == target.address,
        );
        return verifyJournalEntry(entry);
      },
    );
    if (!await policy.checkAvailability(network, transport.capabilities) ||
        !_active) {
      throw StateError('Unavailable');
    }
    final scheduler = _scheduler = ReconciliationService.gateway(
      journal,
      transport,
      mode,
    );
    final ready = await policy.reconcile(network, () async {
      await scheduler.poll();
      return _active;
    });
    if (!ready || mode() != RelayMode.enabled || !context.mounted) {
      throw StateError('Transfers disabled');
    }
    final coordinator = StellarSigningCoordinator(
      wallet: id,
      network: network,
      source: target.address,
      accounts: accounts,
      admission: policy,
    );
    late LedgerParameters latest;
    final pending = await coordinator.confirmAndPersist(
      context: context,
      request: (
        operation: StellarOperation.changeTrust,
        destination: null,
        asset: pinnedUsdc(network),
        amountOrLimit: StellarNumbers.maxI64,
        memo: MemoInput(StellarMemoType.none, '', MemoOrigin.manual),
      ),
      acknowledgedNoMemo: false,
      refresh: () async {
        if (mode() != RelayMode.enabled) throw StateError('Session ended');
        final evidence = await _reader.check(target);
        final account = evidence?.account;
        if (account is! ActiveStellarAccount ||
            evidence?.ledger == null ||
            mode() != RelayMode.enabled) {
          throw StateError('Refresh required');
        }
        latest = evidence!.ledger!;
        return (
          source: account,
          recipient: null,
          ledger: latest,
          fees: evidence.stats,
          assets: evidence.assets,
          flag: MemoFlag.unavailable,
          memoObservation: null,
        );
      },
      confirm: (review) => confirm(review, latest),
    );
    if (pending != null && mode() == RelayMode.enabled) {
      try {
        await scheduler.poll();
      } catch (_) {
        // The signed entry is already durable. Never imply the relay failed.
      }
    }
    return pending;
  }
}
