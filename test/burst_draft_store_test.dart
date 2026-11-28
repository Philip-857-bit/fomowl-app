import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:fomowl_wallet/features/burst/burst_draft_store.dart';
import 'package:fomowl_wallet/features/burst/burst_transaction_executor.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MemoryStorage extends FlutterSecureStorage {
  final values = <String, String>{};
  @override
  Future<void> write({
    required String key,
    required String? value,
    AndroidOptions? aOptions,
    AppleOptions? iOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value != null) values[key] = value;
  }

  @override
  Future<String?> read({
    required String key,
    AndroidOptions? aOptions,
    AppleOptions? iOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values[key];
  @override
  Future<void> delete({
    required String key,
    AndroidOptions? aOptions,
    AppleOptions? iOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    values.remove(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'production Burst keeps drafts and submission recovery separate',
    () async {
      final storage = MemoryStorage();
      final stagingDrafts = BurstDraftStore(storage: storage);
      final productionDrafts = BurstDraftStore(
        storage: storage,
        production: true,
      );
      await stagingDrafts.write('account', '0xabc', 56, {
        'request': {'id': 'draft'},
      });
      expect(await productionDrafts.read('account', '0xabc', 56), isNull);
      await productionDrafts.write('account', '0xabc', 56, {
        'request': {'id': 'live'},
      });
      await productionDrafts.clear('account', '0xabc', 56);
      expect(
        (await stagingDrafts.read('account', '0xabc', 56))?['request']['id'],
        'draft',
      );

      SharedPreferences.setMockInitialValues({});
      final stagingJournal = BurstPreferencesJournal();
      final productionJournal = BurstPreferencesJournal(production: true);
      await stagingJournal.write('ref', {'hash': 'staging'});
      expect(await productionJournal.read('ref'), isNull);
      await productionJournal.write('ref', {'hash': 'production'});
      await productionJournal.clear('ref');
      expect(await stagingJournal.read('ref'), {'hash': 'staging'});
    },
  );

  test('deleting a campaign clears only its matching recovery draft', () async {
    final store = BurstDraftStore(storage: MemoryStorage());
    await store.write('a', '0xabc', 56, {
      'request': {'idempotencyKey': 'one'},
      'prepared': {
        'campaign': {'id': 'pending'},
      },
    });
    await store.clearCampaign('a', '0xabc', 56, 'other');
    expect(await store.read('a', '0xabc', 56), isNotNull);
    await store.clearCampaign('a', '0xabc', 56, 'pending');
    expect(await store.read('a', '0xabc', 56), isNull);
  });
  test('persists draft only for its account, wallet, and network', () async {
    final storage = MemoryStorage();
    final store = BurstDraftStore(storage: storage);
    await store.write('account-a', '0xABC', 56, {
      'request': {'idempotencyKey': 'one'},
      'prepared': {'joinCode': 'ABC'},
    });
    expect(
      (await store.read('account-a', '0xabc', 56))?['prepared']['joinCode'],
      'ABC',
    );
    expect(await store.read('account-b', '0xabc', 56), isNull);
    expect(await store.read('account-a', '0xdef', 56), isNull);
    expect(await store.read('account-a', '0xabc', 1), isNull);
    await store.clear('account-a', '0xabc', 56);
    expect(await store.read('account-a', '0xabc', 56), isNull);
  });
}
