import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/journal.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/services/storage_service.dart';
import 'package:fomowl_wallet/services/stellar/submission/journal_codec.dart';
import 'package:fomowl_wallet/services/stellar/submission/journal_state_machine.dart';
import 'package:fomowl_wallet/services/stellar/submission/journal_store.dart';
import '../../helpers/bitcoin_memory_store.dart';
import 'journal_samples.dart';

const activeKey = 'stellar_journal_v1_0xabc_stellar:testnet';
const archiveKey = 'stellar_journal_archive_v1_0xabc_stellar:testnet';

class _Memory extends MemoryStore {
  int? crash;
  @override
  Future<void> write({required String key, required String value}) async {
    if (crash == writes.length) throw StateError('simulated interruption');
    await super.write(key: key, value: value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Memory memory;
  late StorageService storage;
  late JournalStore store;
  JournalStore open([StellarNetwork net = network]) =>
      JournalStore(storage.stellarAccounts, '0xABC', net);
  const codec = JournalCodec(network);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    memory = _Memory();
    storage = StorageService(secureStore: memory);
    store = open();
  });
  // Property 25
  test(
    'interruption at every persistence boundary preserves recoverable state',
    () async {
      for (var crash = 0; crash <= 5; crash++) {
        memory = _Memory()..crash = crash;
        storage = StorageService(secureStore: memory);
        store = open();
        final initial = entry();
        final sending = JournalStateMachine(
          initial,
        ).beginAttempt(now, hashCheckedNotFound: false);
        final sent = JournalStateMachine(
          sending,
        ).response(RelayOutcome.accepted, now);
        Future<void> run() async {
          await store.insert(initial);
          await store.apply(initial, OpenEntry(sending));
          await store.apply(sending, OpenEntry(sent));
          await store.apply(
            sent,
            JournalStateMachine(sent).applied(applied(), now),
          );
        }

        if (crash == 5) {
          await run();
        } else {
          await expectLater(run(), throwsStateError);
        }
        memory.crash = null;
        final restored = await open().snapshot();
        expect(
          restored.active.length + restored.archive.length,
          crash == 0 ? 0 : 1,
        );
        if (crash >= 4) {
          expect(restored.archive.single.outcome, TerminalOutcome.confirmed);
          expect(memory.values[archiveKey], isNot(contains('envelope')));
          expect(memory.values[activeKey], '[]');
          await expectLater(store.insert(initial), throwsStateError);
        } else if (crash > 0) {
          final prior = restored.active.single;
          expect(prior.envelopeXdr, initial.envelopeXdr);
          expect(
            JournalStateMachine(prior).restart(now).state,
            [
              null,
              JournalState.pending,
              JournalState.unknownOutcome,
              JournalState.submitted,
            ][crash],
          );
        }
      }
    },
  );
  test(
    'wallet removal revokes old writers, journal and archive are network scoped',
    () async {
      final other = open(StellarNetwork.pubnet);
      await store.insert(entry());
      expect((await other.snapshot()).active, isEmpty);
      await other.insert(entry(net: StellarNetwork.pubnet));
      final e = entry();
      await store.apply(e, JournalStateMachine(e).applied(applied(), now));
      expect((await other.snapshot()).archive, isEmpty);
      expect((await other.snapshot()).active, hasLength(1));
      await storage.stellarAccounts.deleteWallet('0xabc');
      expect(memory.values, isEmpty);
      await expectLater(store.insert(entry()), throwsStateError);
    },
  );
  test(
    'both active bounds fail closed without evicting open entries',
    () async {
      for (final large in [false, true]) {
        final envelope = large ? base64Encode(List.filled(6144, 1)) : null;
        final records = <String>[];
        while (records.length < 32) {
          final candidate = codec.encode(
            entry(
              n: records.length,
              state: JournalState.unresolved,
              envelope: envelope,
            ),
          );
          if (utf8.encode('[${[...records, candidate].join(',')}]').length >
              128 * 1024) {
            break;
          }
          records.add(candidate);
        }
        final count = records.length;
        expect(count, large ? lessThan(32) : equals(32));
        memory.values[activeKey] = '[${records.join(',')}]';
        final before = memory.values[activeKey];
        expect((await store.snapshot()).active, hasLength(count));
        await expectLater(
          store.insert(entry(n: 99, envelope: envelope)),
          throwsStateError,
        );
        expect(memory.values[activeKey], before);
      }
    },
  );
  test('oldest terminal records pruned first by age and byte limit', () {
    final records = List<TerminalRecord>.generate(
      2010,
      (i) => (
        identity: entry(n: i).identity,
        outcome: TerminalOutcome.confirmed,
        alternate: null,
        terminalAt: now.subtract(Duration(seconds: i)),
        feeChargedStroops: BigInt.one,
      ),
    );
    final packed = store.compactArchive(records.reversed, now);
    expect(
      utf8.encode(packed).length,
      lessThanOrEqualTo(JournalStore.archiveBytes),
    );
    final rows = jsonDecode(packed) as List;
    expect(rows.length, inInclusiveRange(1, 2000));
    for (var i = 0; i < rows.length; i++) {
      expect(rows[i]['intent'], 'id$i');
    }
    expect(
      store.compactArchive(records, now.add(const Duration(days: 91))),
      '[]',
    );
    expect(
      jsonDecode(
        store.compactArchive(records, now.add(const Duration(days: 90))),
      ),
      hasLength(1),
    );
  });
  test(
    'unreadable envelope permits observation only, damaged journal cannot be replaced',
    () async {
      await store.insert(entry());
      final rows = jsonDecode(memory.values[activeKey]!);
      rows[0]['envelope'] = 'not base64';
      memory.values[activeKey] = jsonEncode(rows);
      final recovered = (await store.snapshot()).active.single;
      expect(recovered.envelopeXdr, isEmpty);
      expect(
        () => JournalStateMachine(
          recovered,
        ).beginAttempt(now, hashCheckedNotFound: true),
        throwsStateError,
      );
      expect(
        JournalStateMachine(recovered).applied(applied(), now).record.outcome,
        TerminalOutcome.confirmed,
      );
      memory.values[activeKey] = '{';
      await expectLater(store.insert(entry(n: 2)), throwsFormatException);
      expect(memory.values[activeKey], '{');
    },
  );
  test(
    'silent write loss and stale concurrent responses are rejected',
    () async {
      memory.dropWrites = true;
      await expectLater(store.insert(entry()), throwsStateError);
      memory.dropWrites = false;
      final e = entry();
      await store.insert(e);
      await expectLater(store.insert(entry(n: 1)), throwsStateError);
      final next = JournalStateMachine(
        e,
      ).beginAttempt(now, hashCheckedNotFound: false);
      await store.apply(e, OpenEntry(next));
      await expectLater(store.apply(e, OpenEntry(next)), throwsStateError);
    },
  );
}
