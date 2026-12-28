import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/journal.dart';
import 'package:fomowl_wallet/services/storage_service.dart';
import 'package:fomowl_wallet/services/stellar/network/stellar_error_mapper.dart';
import 'package:fomowl_wallet/services/stellar/submission/journal_store.dart';
import 'package:fomowl_wallet/services/stellar/submission/journal_state_machine.dart';
import 'package:fomowl_wallet/services/stellar/submission/relay_scheduler.dart';
import 'package:fomowl_wallet/services/stellar/submission/reconciliation_service.dart';
import '../../helpers/bitcoin_memory_store.dart';
import 'journal_samples.dart';

void main() {
  late JournalStore store;
  late ReconciliationService service;
  late DateTime time;
  late RelayMode mode;
  late String status;
  late BigInt? seq;
  late Map<String, dynamic> reply, alternate;
  final calls = <String>[];
  final bytes = <String>[];
  void restart() {
    service = ReconciliationService(
      store: store,
      clock: () => time,
      policy: () => mode,
      submit: (e) async {
        calls.add('submit');
        bytes.add(e.envelopeXdr);
        final persisted = (await store.snapshot()).active.single;
        expect(persisted.attempts.last.outcome, isNull);
        expect(persisted.envelopeXdr, e.envelopeXdr);
        if (reply['status'] == 'timeout') {
          throw const StellarGatewayError(
            'STELLAR_PROVIDER_TIMEOUT',
            uncertain: true,
          );
        }
        return {'transactionHash': hash, ...reply};
      },
      status: (id) async {
        calls.add('status');
        if (status == 'offline') {
          throw const StellarGatewayError('STELLAR_PROVIDER_UNAVAILABLE');
        }
        return {
          'transactionHash': id.transactionHash,
          'status': status,
          'feeChargedStroops': '100',
        };
      },
      sequence: (id) async {
        calls.add('sequence');
        return (
          network: network,
          accountId: source,
          sequence: seq,
          observedLedger: (sequence: 44, closeTime: time),
        );
      },
      lookup: (_) async {
        calls.add('lookup');
        return alternate;
      },
    );
  }

  Future<void> tick(int seconds) async {
    time = now.add(Duration(seconds: seconds));
    await service.poll();
  }

  Future<JournalEntry> current() async =>
      (await store.snapshot()).active.single;
  setUp(() async {
    store = JournalStore(
      StorageService(secureStore: MemoryStore()).stellarAccounts,
      'wallet',
      network,
    );
    calls.clear();
    bytes.clear();
    time = now;
    seq = sequence - BigInt.one;
    mode = RelayMode.enabled;
    status = 'not_found';
    reply = {'status': 'timeout'};
    alternate = {'result': 'not_found_in_coverage', 'scanExhausted': true};
    restart();
    await store.insert(entry());
  });
  tearDown(() => service.dispose());
  test(
    'four identical persisted relays, bounded across restart and concurrent ticks',
    () async {
      await Future.wait([service.poll(), service.poll()]);
      await tick(1);
      expect(bytes, hasLength(1));
      await tick(2);
      service.dispose();
      restart();
      await tick(6);
      await tick(14);
      await tick(25);
      expect(bytes, List.filled(4, entry().envelopeXdr));
      expect((await current()).attempts, hasLength(4));
      expect(calls.where((c) => c == 'status'), hasLength(4));
      status = 'success';
      await tick(30);
      expect(
        (await store.snapshot()).archive.single.outcome,
        TerminalOutcome.confirmed,
      );
    },
  );
  test(
    'in flight delay survives restart and pending status prevents relay',
    () async {
      reply = {'status': 'in_flight', 'retryAfterSeconds': 9};
      await tick(0);
      expect((await current()).attempts, isEmpty);
      service.dispose();
      restart();
      await tick(8);
      expect(calls, ['submit']);
      status = 'pending';
      await tick(9);
      expect((await current()).state, JournalState.submitted);
      expect(bytes, hasLength(1));
    },
  );
  test(
    'shutdown stops traffic and read-only pause allows a late failure',
    () async {
      await tick(0);
      mode = RelayMode.shutdown;
      await tick(5);
      expect(calls, ['submit']);
      mode = RelayMode.observeOnly;
      await tick(10);
      status = 'failed';
      await tick(15);
      expect(bytes, hasLength(1));
      final record = (await store.snapshot()).archive.single;
      expect(record.outcome, TerminalOutcome.failed);
      expect(record.feeChargedStroops, BigInt.from(100));
    },
  );
  test(
    'missing provider is not permission to resend and expiry needs a later ledger',
    () async {
      await tick(0);
      status = 'offline';
      await tick(2);
      await tick(120);
      expect((await current()).state, JournalState.unknownOutcome);
      await tick(135);
      expect(bytes, hasLength(1));
      expect(
        (await store.snapshot()).archive.single.outcome,
        TerminalOutcome.expired,
      );
    },
  );
  test(
    'an exhausted scan stays unresolved until a late alternate is found',
    () async {
      await tick(0);
      seq = sequence;
      for (final t in [2, 4, 8, 16]) {
        if (t == 8) {
          service.dispose();
          restart();
        }
        await tick(t);
      }
      expect((await current()).state, JournalState.unresolved);
      expect(calls.where((c) => c == 'lookup'), hasLength(4));
      await tick(16 + 604800);
      expect((await current()).state, JournalState.needsReview);
      alternate = {
        'result': 'found',
        'transaction': {
          'sourceAccount': source,
          'sourceAccountSequence': sequence.toString(),
          'transactionHash': 'a' * 64,
          'successful': false,
          'feeChargedStroops': '100',
        },
      };
      await tick(16 + 604800 + 86400);
      expect(
        (await store.snapshot()).archive.single.outcome,
        TerminalOutcome.superseded,
      );
      final other = (await store.snapshot()).archive.single.alternate!;
      expect(other.hash, 'a' * 64);
      expect(other.successful, isFalse);
      expect(other.fee, BigInt.from(100));
      expect(bytes, hasLength(1));
    },
  );
  test(
    'crash between recording attempt and dispatch checks hash first',
    () async {
      final e = await current();
      final attempt = JournalStateMachine(
        e,
      ).beginAttempt(now, hashCheckedNotFound: false);
      await store.apply(e, OpenEntry(attempt));
      status = 'success';
      await tick(1);
      expect(calls, ['status']);
      expect(
        (await store.snapshot()).archive.single.outcome,
        TerminalOutcome.confirmed,
      );
    },
  );
}
