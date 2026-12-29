// Use only on disposable test installs. Never clear the entire secure store.
// Run normally for the size checks, then run with STELLAR_JOURNAL_PHASE=
// interrupt via --dart-define. Terminate the test app externally while the
// write loop is running. Relaunch the same install with phase=restart.
// Do not uninstall or clear app data between the two runs.
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/services/secure_store.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_account_store.dart';
import 'package:fomowl_wallet/services/stellar/submission/journal_store.dart';

const _wallet = 'device_fixture_journal_only';
const _network = StellarNetwork.testnet;
const _marker = 'stellar_durability_test_in_progress';
const _secure = FlutterSecureStoreAdapter();

String _key(bool archive) =>
    'stellar_journal_${archive ? 'archive_' : ''}v1_${_wallet}_${_network.networkKey}';

// Valid JSON padded with ASCII whitespace. The two complete snapshots are
// distinguishable at both ends and hit the exact byte ceilings.
String _payload(bool archive, bool alternate) {
  final size = archive ? JournalStore.archiveBytes : JournalStore.activeBytes;
  final unit = alternate ? '\t' : ' ';
  return '$unit[${unit * (size - 4)}]$unit';
}

Future<void> _write(bool archive, bool alternate) async {
  final store = StellarAccountStore(_secure, SharedPreferences.getInstance);
  await store.withJournal(_wallet, store.capture(_wallet), _network, (
    read,
    write,
  ) async {
    final next = _payload(archive, alternate);
    await write(archive, next);
    expect(await read(archive) == next, isTrue);
  });
}

Future<void> _verify() async {
  for (final archive in [false, true]) {
    final raw = await _secure.read(key: _key(archive));
    expect(
      raw != null &&
          (raw == _payload(archive, false) || raw == _payload(archive, true)),
      isTrue,
      reason: 'Missing or torn journal after restart',
    );
  }
  final store = StellarAccountStore(_secure, SharedPreferences.getInstance);
  final snapshot = await JournalStore(store, _wallet, _network).snapshot();
  expect(snapshot.active, isEmpty);
  expect(snapshot.archive, isEmpty);
}

Future<void> _cleanup() async {
  for (final key in [_key(false), _key(true), _marker]) {
    await _secure.delete(key: key);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const phase = String.fromEnvironment(
    'STELLAR_JOURNAL_PHASE',
    defaultValue: 'bounds',
  );
  testWidgets(
    'secure journal durability: $phase',
    (tester) async {
      expect(Platform.isAndroid || Platform.isIOS, isTrue);
      final marker = await _secure.read(key: _marker);
      if (phase == 'restart') {
        expect(marker, 'armed');
        await _verify();
        await _cleanup();
        return;
      }
      expect(
        marker,
        isNull,
        reason:
            'Finish the interrupted restart check before starting another run',
      );
      expect(['interrupt', 'bounds'], contains(phase));
      for (final archive in [false, true]) {
        await _write(archive, false);
      }
      await _verify();
      if (phase == 'interrupt') {
        await _secure.write(key: _marker, value: 'armed');
        // An interrupted runner is expected here. Only the restart phase verifies
        // persisted bytes. A loop that completes normally is not evidence of a kill.
        for (var i = 0; i < 200; i++) {
          final pending = _write(i.isOdd, (i ~/ 2).isEven);
          if (i % 10 == 0) stdout.writeln('STELLAR_JOURNAL_WRITE_LOOP $i');
          await pending;
        }
        await _cleanup();
        fail('Process was not interrupted');
      }
      for (final archive in [false, true]) {
        final tooLarge = '${_payload(archive, true)} ';
        expect(
          utf8.encode(tooLarge).length,
          (archive ? JournalStore.archiveBytes : JournalStore.activeBytes) + 1,
        );
        await _secure.write(key: _key(archive), value: tooLarge);
        final store = StellarAccountStore(
          _secure,
          SharedPreferences.getInstance,
        );
        await expectLater(
          JournalStore(store, _wallet, _network).snapshot(),
          throwsFormatException,
        );
        expect(await _secure.read(key: _key(archive)) == tooLarge, isTrue);
        await _write(archive, true);
      }
      await _verify();
      await _cleanup();
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
