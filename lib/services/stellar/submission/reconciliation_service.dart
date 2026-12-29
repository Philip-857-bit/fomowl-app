import 'dart:async';
import '../../../models/stellar/account.dart';
import '../../../models/stellar/journal.dart';
import '../../../models/stellar/values.dart';
import '../network/codecs/schema.dart';
import '../network/endpoints/account_client.dart';
import '../network/endpoints/transaction_client.dart';
import '../network/stellar_error_mapper.dart';
import '../network/stellar_http_transport.dart';
import 'journal_state_machine.dart';
import 'journal_store.dart';
import 'relay_scheduler.dart';
import 'source_lock.dart';

/// Per-wallet, per-network scheduler. The session owner starts it on unlock
/// and stops it when the wallet changes. Timers never retain envelopes.
class ReconciliationService {
  final JournalStore store;
  final DateTime Function() clock;
  final RelayMode Function() policy;
  final Future<Wire> Function(JournalIdentity) status;
  final Future<Wire> Function(JournalIdentity) lookup;
  final Future<SequenceObservation> Function(JournalIdentity) sequence;
  final Future<Wire> Function(JournalEntry) submit;
  final _next = <String, DateTime>{};

  Timer? _timer;
  Future<void>? _running;
  bool _disposed = false;
  RelayMode get mode => _disposed ? RelayMode.shutdown : policy();
  late final _relay = RelayScheduler(store, clock, () => mode, submit);

  ReconciliationService({
    required this.store,
    required this.clock,
    required this.policy,
    required this.status,
    required this.lookup,
    required this.sequence,
    required this.submit,
  });

  factory ReconciliationService.gateway(
    JournalStore store,
    StellarHttpTransport client,
    RelayMode Function() policy,
  ) => ReconciliationService(
    store: store,
    clock: DateTime.now,
    policy: policy,
    status: (id) => client.transaction(id.network, id.transactionHash),
    lookup: (id) => client.sequenceLookup(id.network, id.source, id.sequence),
    sequence: (id) => client.accountSequence(id.network, id.source),
    submit: client.submit,
  );

  void start({required void Function() onStorageError}) {
    if (_disposed) throw StateError('Disposed Stellar session');
    _timer?.cancel();
    void tick() {
      if (_running == null && mode != RelayMode.shutdown) {
        unawaited(
          poll().catchError((Object _) {
            onStorageError();
          }),
        );
      }
    }

    _timer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
    tick();
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }

  Future<void> poll() => _running ??= _poll().whenComplete(() {
    _running = null;
  });

  Future<void> _poll() async {
    if (mode == RelayMode.shutdown) return;
    final entries = (await store.snapshot()).active;
    final live = entries.map((e) => e.identity.transactionHash).toSet();
    _next.removeWhere((k, _) => !live.contains(k));

    for (final e in entries) {
      if (mode == RelayMode.shutdown) return;
      final hash = e.identity.transactionHash;
      final now = clock();
      if ((_next[hash]?.isAfter(now) ?? false) ||
          (e.retryAt?.isAfter(now) ?? false)) {
        continue;
      }
      _next[hash] = now.add(_interval(e, now));
      try {
        await _step(e);
      } on StellarGatewayError catch (error) {
        final delay = error.retryAfterSeconds;
        if (delay != null) {
          _next[hash] = clock().add(
            Duration(seconds: delay.clamp(1, 2147483647)),
          );
        }
      }
    }
  }

  Duration _interval(JournalEntry e, DateTime now) {
    if (e.state == JournalState.needsReview) return const Duration(days: 1);
    if (e.state == JournalState.unresolved) {
      final age = now.difference(e.unresolvedSince!);
      for (final offset in [1, 5, 15, 60]) {
        final target = Duration(minutes: offset);
        if (age < target) return target - age;
      }
      final remaining = const Duration(days: 7) - age;
      if (remaining > Duration.zero && remaining < const Duration(hours: 6)) {
        return remaining;
      }
      return const Duration(hours: 6);
    }
    return Duration(
      seconds: now.difference(e.createdAt).inMinutes < 2 ? 5 : 15,
    );
  }

  Future<void> _step(JournalEntry original) async {
    var e = JournalStateMachine(original).restart(clock());
    Future<void> save(JournalEntry next) async {
      await store.apply(e, OpenEntry(next));
      e = next;
    }

    if (!identical(e, original)) await store.apply(original, OpenEntry(e));
    final id = e.identity;
    final hash = id.transactionHash;
    if (mode == RelayMode.shutdown) return;
    if (e.state == JournalState.pending &&
        mode == RelayMode.enabled &&
        RelayScheduler.beforeExpiry(e, clock())) {
      await _dispatch(e, false);
      return;
    }
    final escalated = JournalStateMachine(e).escalate(clock());
    if (!identical(escalated, e)) await save(escalated);
    if (mode == RelayMode.shutdown) return;
    Wire data;
    try {
      data = await status(id);
    } on StellarGatewayError catch (error) {
      // A missing hash provider does not prevent independent ledger evidence.
      // Never interpret this as permission to resend.
      if (error.retryAfterSeconds != null ||
          !const {
            'STELLAR_PROVIDER_UNAVAILABLE',
            'STELLAR_PROVIDER_TIMEOUT',
          }.contains(error.code)) {
        rethrow;
      }
      data = {'transactionHash': hash, 'status': 'unavailable'};
    }
    if (data['transactionHash'] != hash || mode == RelayMode.shutdown) return;
    final kind = data['status'];
    if (kind == 'success' || kind == 'failed') {
      await store.apply(
        e,
        JournalStateMachine(e).applied((
          network: id.network,
          source: id.source,
          sequence: id.sequence,
          hash: hash,
          successful: kind == 'success',
          feeChargedStroops: StellarNumbers.stroops(data['feeChargedStroops']),
        ), clock()),
      );
      return;
    }
    if (kind == 'pending' && holdsSource(e)) {
      final next = JournalStateMachine(e).pendingByHash(hash, clock());
      if (!identical(next, e)) await save(next);
    }
    if (kind == 'rejected' &&
        data['resultCode'] == 'txMALFORMED' &&
        holdsSource(e)) {
      await save(JournalStateMachine(e).cachedMalformed(clock()));
    }
    if (holdsSource(e)) {
      if (mode == RelayMode.shutdown) return;
      final observation = await sequence(id);
      if (mode == RelayMode.shutdown ||
          observation.network != id.network ||
          observation.accountId != id.source) {
        return;
      }
      final change = JournalStateMachine(e).observe(observation, clock());
      if (change is FinishedEntry) {
        await store.apply(e, change);
        return;
      }
      final next = (change as OpenEntry).entry;
      if (!identical(next, e)) await save(next);
    }
    if (mode == RelayMode.shutdown) return;
    if (!holdsSource(e)) {
      await _alternate(e);
    } else if (kind == 'not_found' &&
        e.state == JournalState.unknownOutcome &&
        mode == RelayMode.enabled) {
      await _dispatch(e, true);
    }
  }

  Future<void> _dispatch(JournalEntry e, bool missing) async {
    await _relay.relay(e, hashMissing: missing);
    final current = (await store.snapshot()).active
        .where((a) => a.identity.transactionHash == e.identity.transactionHash)
        .firstOrNull;
    if (current != null &&
        current.state == JournalState.unknownOutcome &&
        current.attempts.length < 4 &&
        current.envelopeXdr.isNotEmpty &&
        RelayScheduler.beforeExpiry(current, clock())) {
      final due = RelayScheduler.due(current);
      if (due.isAfter(clock())) _next[current.identity.transactionHash] = due;
    }
  }

  Future<void> _alternate(JournalEntry e) async {
    final id = e.identity;
    final hash = id.transactionHash;
    Wire? data;
    try {
      data = await lookup(id);
    } on StellarGatewayError {
      if (e.state != JournalState.sequenceConsumed) rethrow;
    }
    if (mode == RelayMode.shutdown) return;
    if (data?['result'] == 'found') {
      final tx = data!['transaction'];
      await store.apply(
        e,
        JournalStateMachine(e).applied(
          (
            network: id.network,
            source: tx['sourceAccount'] as String,
            sequence: StellarNumbers.stroops(tx['sourceAccountSequence']),
            hash: tx['transactionHash'] as String,
            successful: tx['successful'] as bool,
            feeChargedStroops: StellarNumbers.stroops(tx['feeChargedStroops']),
          ),
          clock(),
          bySequence: true,
        ),
      );
    } else if (e.state == JournalState.sequenceConsumed) {
      final count = e.lookupMisses + 1;
      if (count >= 4) {
        await store.apply(
          e,
          OpenEntry(JournalStateMachine(e).lookupExhausted(clock())),
        );
        _next[hash] = clock().add(const Duration(minutes: 1));
      } else {
        final due = clock().add(Duration(seconds: 1 << count));
        await store.apply(
          e,
          OpenEntry(JournalStateMachine(e).retryLookup(clock(), due)),
        );
        _next[hash] = due;
      }
    }
  }
}
