import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fomowl_wallet/services/storage_service.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_wallet_safety.dart';
import 'package:fomowl_wallet/services/stellar/submission/journal_store.dart';
import '../../helpers/bitcoin_memory_store.dart';
import '../submission/journal_samples.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'removal warning follows the wallet and survives unreadable local state',
    () async {
      SharedPreferences.setMockInitialValues({});
      final memory = MemoryStore();
      final storage = StorageService(
        secureStore: memory,
        sharedPreferences: await SharedPreferences.getInstance(),
      );
      final safety = StellarWalletSafety(storage);
      expect(await safety.removalWarning('first'), isFalse);
      final store = JournalStore(storage.stellarAccounts, 'first', network);
      await store.insert(entry());
      expect(await safety.removalWarning('first'), isTrue);
      expect(await safety.removalWarning('second'), isFalse);
      memory.values[memory.values.keys.single] = 'broken';
      expect(await safety.removalWarning('first'), isTrue);
      expect(memory.values.values.single, 'broken');
    },
  );
}
