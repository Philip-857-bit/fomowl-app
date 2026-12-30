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
import '../network/endpoints/account_client.dart';
import '../network/codecs/account_codec.dart';
import '../account/stellar_reserves.dart';
import '../crypto/stellar_native_crypto.dart';
import '../network/stellar_http_transport.dart';
import '../submission/journal_store.dart';
import '../submission/reconciliation_service.dart';
import '../submission/relay_scheduler.dart';
import 'stellar_intent_service.dart';
import 'stellar_memo_policy.dart';
import 'stellar_signing_coordinator.dart';

/// A network-scoped Stellar transfer session gated by StellarRolloutPolicy.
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

  Future<JournalIdentity?> addAsset(
    BuildContext context,
    IssuedAsset asset,
    Future<bool> Function(StellarReview, LedgerParameters) confirm, {
    void Function(JournalIdentity identity)? onSubmitting,
    void Function(JournalIdentity identity, StellarSubmissionOutcome outcome)?
    onProgress,
    bool Function()? keepWaiting,
  }) => _execute(
    context,
    confirm,
    (
      operation: StellarOperation.changeTrust,
      destination: null,
      asset: asset,
      amountOrLimit: StellarNumbers.maxI64,
      memo: MemoInput(StellarMemoType.none, '', MemoOrigin.manual),
    ),
    false,
    onSubmitting: onSubmitting,
    onProgress: onProgress,
    keepWaiting: keepWaiting,
  );

  Future<JournalIdentity?> removeAsset(
    BuildContext context,
    IssuedAsset asset,
    Future<bool> Function(StellarReview, LedgerParameters) confirm, {
    void Function(JournalIdentity identity)? onSubmitting,
    void Function(JournalIdentity identity, StellarSubmissionOutcome outcome)?
    onProgress,
    bool Function()? keepWaiting,
  }) => _execute(
    context,
    confirm,
    (
      operation: StellarOperation.changeTrust,
      destination: null,
      asset: asset,
      amountOrLimit: BigInt.zero,
      memo: MemoInput(StellarMemoType.none, '', MemoOrigin.manual),
    ),
    false,
    onSubmitting: onSubmitting,
    onProgress: onProgress,
    keepWaiting: keepWaiting,
  );

  Future<JournalIdentity?> addUsdc(
    BuildContext context,
    Future<bool> Function(StellarReview, LedgerParameters) confirm, {
    void Function(JournalIdentity identity)? onSubmitting,
    void Function(JournalIdentity identity, StellarSubmissionOutcome outcome)?
    onProgress,
    bool Function()? keepWaiting,
  }) => addAsset(
    context,
    pinnedUsdc(target.network),
    confirm,
    onSubmitting: onSubmitting,
    onProgress: onProgress,
    keepWaiting: keepWaiting,
  );

  Future<JournalIdentity?> removeUsdc(
    BuildContext context,
    Future<bool> Function(StellarReview, LedgerParameters) confirm, {
    void Function(JournalIdentity identity)? onSubmitting,
    void Function(JournalIdentity identity, StellarSubmissionOutcome outcome)?
    onProgress,
    bool Function()? keepWaiting,
  }) => removeAsset(
    context,
    pinnedUsdc(target.network),
    confirm,
    onSubmitting: onSubmitting,
    onProgress: onProgress,
    keepWaiting: keepWaiting,
  );

  Future<JournalIdentity?> send(
    BuildContext context,
    StellarSummary payment,
    bool acknowledged,
    Future<bool> Function(StellarReview, LedgerParameters) confirm, {
    void Function(JournalIdentity identity)? onSubmitting,
    void Function(JournalIdentity identity, StellarSubmissionOutcome outcome)?
    onProgress,
    bool Function()? keepWaiting,
  }) async {
    final d = payment.destination;
    if (payment.operation != StellarOperation.payment || d == null) {
      throw StateError('Invalid payment');
    }
    final parsed = await const StellarNativeCrypto().decode(d.address);
    if (parsed.baseAccount != d.baseAccount ||
        parsed.muxedId != d.muxedId ||
        !context.mounted) {
      throw StateError('Invalid destination');
    }
    return _execute(
      context,
      confirm,
      payment,
      acknowledged,
      onSubmitting: onSubmitting,
      onProgress: onProgress,
      keepWaiting: keepWaiting,
    );
  }

  Future<JournalIdentity?> _execute(
    BuildContext context,
    Future<bool> Function(StellarReview, LedgerParameters) confirm,
    StellarSummary? payment,
    bool acknowledged, {
    void Function(JournalIdentity identity)? onSubmitting,
    void Function(JournalIdentity identity, StellarSubmissionOutcome outcome)?
    onProgress,
    bool Function()? keepWaiting,
  }) async {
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
            'postAccount' ||
            'postDestination' ||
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
      request:
          payment ??
          (
            operation: StellarOperation.changeTrust,
            destination: null,
            asset: pinnedUsdc(network),
            amountOrLimit: StellarNumbers.maxI64,
            memo: MemoInput(StellarMemoType.none, '', MemoOrigin.manual),
          ),
      acknowledgedNoMemo: acknowledged,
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
        StellarAccountState? recipient;
        ObservedLedger? observation;
        var flag = MemoFlag.unavailable;
        if (payment != null && payment.operation == StellarOperation.payment) {
          final destination = payment.destination!;
          final asset = payment.asset;
          final wire = await transport.destination(
            network,
            destination,
            asset: asset is IssuedAsset ? asset : null,
          );
          observation = observed(wire['observedLedger']);
          if (!freshLedger(
            observation,
            DateTime.now(),
            const Duration(seconds: 30),
          )) {
            throw StateError('Stale destination');
          }
          recipient = await transport.account(network, destination.baseAccount);
          final expected = recipient is ActiveStellarAccount
              ? 'found'
              : 'not_found';
          if (recipient is AccountUnavailable ||
              expected != wire['existence']) {
            throw StateError('Inconsistent destination');
          }
          flag = switch (wire['memoRequired']) {
            'required' => MemoFlag.required,
            'not_set' => MemoFlag.notSet,
            _ => MemoFlag.unavailable,
          };
          if (asset is IssuedAsset) {
            final line = wire['trustline'];
            if (line is! Map ||
                line['status'] != 'present' ||
                line['authorization'] != 'authorized' ||
                StellarNumbers.stroops(
                      line['receiveCapacityStroops'] as String,
                    ) <
                    payment.amountOrLimit) {
              throw const StellarDestinationBlocked();
            }
          }
        }
        return (
          source: account,
          recipient: recipient,
          ledger: latest,
          fees: evidence.stats,
          assets: evidence.assets,
          flag: flag,
          memoObservation: observation,
        );
      },
      confirm: (review) => confirm(review, latest),
    );
    if (pending != null && mode() == RelayMode.enabled) {
      onSubmitting?.call(pending);
      try {
        await scheduler.poll();
      } catch (_) {
        // The signed entry is already durable. Never imply the relay failed.
      }
      var outcome = _outcomeFor(
        await journal.snapshot(),
        pending.transactionHash,
      );
      onProgress?.call(pending, outcome);
      for (var i = 0; i < 2; i++) {
        if (outcome != StellarSubmissionOutcome.submitted ||
            mode() != RelayMode.enabled ||
            !_active ||
            !(keepWaiting?.call() ?? true)) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 5500));
        if (mode() != RelayMode.enabled ||
            !_active ||
            !(keepWaiting?.call() ?? true)) {
          break;
        }
        try {
          await scheduler.poll();
        } catch (_) {
          break;
        }
        final next = _outcomeFor(
          await journal.snapshot(),
          pending.transactionHash,
        );
        if (next != outcome) {
          outcome = next;
          onProgress?.call(pending, outcome);
        }
      }
    }
    return pending;
  }
}

enum StellarSubmissionOutcome { submitted, confirmed, failed, unknown }

String stellarExplorerTxUrl(StellarNetwork network, String hash) {
  final path = network == StellarNetwork.pubnet ? 'public' : 'testnet';
  return 'https://stellar.expert/explorer/$path/tx/$hash';
}

StellarSubmissionOutcome _outcomeFor(JournalSnapshot snap, String hash) {
  for (final record in snap.archive) {
    if (record.identity.transactionHash == hash) {
      return record.outcome == TerminalOutcome.confirmed
          ? StellarSubmissionOutcome.confirmed
          : StellarSubmissionOutcome.failed;
    }
  }
  for (final entry in snap.active) {
    if (entry.identity.transactionHash == hash) {
      return switch (entry.state) {
        JournalState.submitted => StellarSubmissionOutcome.submitted,
        JournalState.rejected => StellarSubmissionOutcome.failed,
        JournalState.unknownOutcome ||
        JournalState.unresolved ||
        JournalState.needsReview => StellarSubmissionOutcome.unknown,
        _ => StellarSubmissionOutcome.submitted,
      };
    }
  }
  return StellarSubmissionOutcome.submitted;
}

class StellarDestinationBlocked implements Exception {
  const StellarDestinationBlocked();
}

typedef StellarTransferSession = StellarTestnetSession;
