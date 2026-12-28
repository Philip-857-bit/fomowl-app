import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:fomowl_wallet/models/stellar/account.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/services/storage_service.dart';
import 'package:fomowl_wallet/services/wallet_backend_auth_service.dart';
import 'package:fomowl_wallet/services/stellar/network/stellar_http_transport.dart';
import 'package:fomowl_wallet/services/stellar/network/endpoints/account_client.dart';
import 'package:fomowl_wallet/services/stellar/submission/journal_store.dart';
import 'package:fomowl_wallet/services/stellar/history/stellar_history_service.dart';
import '../../helpers/bitcoin_memory_store.dart';
import '../submission/journal_samples.dart';
import 'history_merge_property_test.dart' show historyPage;

class _Auth extends Fake implements WalletBackendAuthService {
  @override
  Future<String> ensureWalletSession(String address) async => 'fixture';
}

void main() {
  const wallet = '0x9858effd232b4033e47d90003d41ec34ecaeda94';
  late StellarHttpTransport transport;
  late StellarHistoryService history;
  late MemoryStore memory;
  late JournalStore journal;
  late Future<http.Response> Function(http.Request) respond;
  final requests = <http.Request>[];
  http.Response page(Map<String, dynamic> changes) => http.Response(
    jsonEncode({...historyPage as Map<String, dynamic>, ...changes}),
    200,
  );
  setUp(() {
    requests.clear();
    memory = MemoryStore();
    final accounts = StorageService(secureStore: memory).stellarAccounts;
    journal = JournalStore(accounts, wallet, network);
    respond = (_) async => page({});
    transport = StellarHttpTransport(
      wallet,
      auth: _Auth(),
      allowed: (_, _) => true,
      client: MockClient((r) {
        requests.add(r);
        return respond(r);
      }),
    );
    history = StellarHistoryService(
      transport: transport,
      store: journal,
      network: network,
      accountId: source,
      clock: () => DateTime.utc(2026, 12, 28),
    );
  });
  tearDown(() {
    history.dispose();
    transport.dispose();
  });
  test(
    'page preserves text, raw memo bytes, u64 IDs, muxed IDs, failures and fees',
    () async {
      final first = await history.refresh();
      expect(first.historyUnavailable, isFalse);
      expect(first.rows, hasLength(7));
      expect(first.olderMayBeMissing, isTrue);
      final items = first.rows.map((r) => r.ledgerItem!).toList();
      expect(items.map((r) => r.memoValue), contains('  deposit 7  '));
      expect(items.map((r) => r.memoValueBase64), contains('/w=='));
      expect(items.map((r) => r.memoValue), contains('18446744073709551615'));
      expect(items.map((r) => r.destination?.muxedId), contains('420'));
      expect(
        items.singleWhere((r) => !r.successful).feeChargedStroops,
        BigInt.from(100),
      );
      respond = (_) async => page({'nextCursor': null});
      final second = await history.older();
      expect(jsonDecode(requests.last.body)['cursor'], '1000100-1');
      expect(second.more, isFalse);
      expect(second.rows, first.rows);
    },
  );
  test(
    'older pages are opt-in; cyclic cursors cannot overwrite loaded rows',
    () async {
      final old = {
        ...historyPage['items'][0] as Map<String, dynamic>,
        'closeTime': '2025-01-01T00:00:00Z',
      };
      respond = (_) async => page({
        'items': [old],
      });
      expect((await history.refresh()).rows, isEmpty);
      expect((await history.older()).rows, hasLength(1));
      expect(requests, hasLength(1));
      final cyclic = await history.older();
      expect(cyclic.historyUnavailable, isTrue);
      expect(cyclic.rows, hasLength(1));
    },
  );
  test(
    'damaged secure journal keeps remote history and refuses new sends',
    () async {
      const key = 'stellar_journal_v1_${wallet}_stellar:testnet';
      memory.values[key] = '{';
      final view = await history.refresh();
      expect(view.journalUnavailable, isTrue);
      expect(view.rows, hasLength(7));
      await expectLater(journal.insert(entry()), throwsFormatException);
      expect(memory.values[key], '{');
      memory.values[key] = '[]';
      expect((await history.view()).journalUnavailable, isFalse);
      expect(requests, hasLength(1));
    },
  );
  test('wallet and network mismatches are rejected before fetching', () {
    for (final net in StellarNetwork.values) {
      final other = JournalStore(
        StorageService(secureStore: memory).stellarAccounts,
        net == network ? '0xother' : wallet,
        net,
      );
      expect(
        () => StellarHistoryService(
          transport: transport,
          store: other,
          network: network,
          accountId: source,
        ),
        throwsStateError,
      );
    }
    expect(requests, isEmpty);
  });
  test('balances_independent_of_history', () async {
    final scenario =
        (fixture('compatibility/storage-and-policy')['lifecycle'] as List)
            .singleWhere((r) => r['id'] == 'balances_independent_of_history');
    final body = (fixture('contract/reads')['cases'] as List).firstWhere(
      (r) => r['id'] == 'account_found_complete',
    )['body'];
    final delayed = Completer<http.Response>();
    respond = (r) async => r.url.path.endsWith('/account')
        ? http.Response(jsonEncode(body), 200)
        : delayed.future;
    final pending = history.refresh();
    final account =
        await transport.account(network, source) as ActiveStellarAccount;
    expect(delayed.isCompleted, isFalse);
    final original = account.balances.first.balance;
    delayed.complete(http.Response('offline', 503));
    expect((await pending).historyUnavailable, isTrue);
    respond = (_) async => page({'truncated': true});
    expect((await history.refresh()).olderMayBeMissing, isTrue);
    respond = (_) async => page({'nextCursor': null});
    await history.older();
    expect(
      account.balances.first.balance != original,
      scenario['expected']['balanceValuesChangedByHistory'],
    );
  });

  test(
    'removing the wallet invalidates the history pager and pending reads',
    () async {
      final started = Completer<void>();
      final delayed = Completer<http.Response>();
      respond = (_) async {
        started.complete();
        return delayed.future;
      };
      final pending = history.refresh();
      await started.future;
      final storage = StorageService(secureStore: memory);
      storage.stellarAccounts.revoke(wallet);
      delayed.complete(page({}));
      await expectLater(pending, throwsStateError);
      await expectLater(history.view(), throwsStateError);
      expect(requests, hasLength(1));
    },
  );
}
