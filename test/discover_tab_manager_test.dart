import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/features/discover/browser/discover_tab_manager.dart';
import 'package:fomowl_wallet/features/discover/browser/discover_tab_storage.dart';
import 'package:fomowl_wallet/features/discover/browser/widgets/discover_tab_overview.dart';
import 'package:fomowl_wallet/features/discover/catalog/discover_catalog_service.dart';
import 'package:fomowl_wallet/features/discover/catalog/discover_catalog_snapshot.dart';
import 'package:fomowl_wallet/features/discover/permissions/dapp_permission_service.dart';
import 'package:fomowl_wallet/l10n/app_localizations.dart';
import 'package:fomowl_wallet/services/secure_store.dart';
import 'package:google_fonts/google_fonts.dart';

import 'helpers/test_fonts.dart';

class _FakeCatalogService extends DiscoverCatalogService {
  _FakeCatalogService({this.pendingSnapshot});

  final Future<DiscoverCatalogSnapshot>? pendingSnapshot;

  @override
  Future<DiscoverCatalogSnapshot> getSnapshot({
    bool forceRefresh = false,
  }) async {
    final pending = pendingSnapshot;
    if (pending != null) return pending;
    return DiscoverCatalogSnapshot(
      dapps: const [],
      fetchedAt: DateTime.utc(2026),
    );
  }
}

class _MemorySecureStore implements SecureStore {
  final Map<String, String> values = <String, String>{};
  Completer<String?>? pendingHistoryRead;
  final historyReadStarted = Completer<void>();

  @override
  Future<void> delete({required String key}) async {
    values.remove(key);
  }

  @override
  Future<void> deleteAll() async => values.clear();

  @override
  Future<String?> read({required String key}) async {
    final pending = pendingHistoryRead;
    if (pending != null && key.startsWith('discover_browser_history_v1_')) {
      historyReadStarted.complete();
      return pending.future;
    }
    return values[key];
  }

  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }
}

Future<DiscoverTabManager> _manager(_MemorySecureStore secureStore) async {
  final manager = DiscoverTabManager(
    catalogService: _FakeCatalogService(),
    permissionService: DappPermissionService(),
    storage: DiscoverTabStorage(secureStore: secureStore),
  );
  await manager.initialize(scopeKey: '0xabc');
  return manager;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('opens the new tab while its catalog is loading', (tester) async {
    final previousFontFetching = GoogleFonts.config.allowRuntimeFetching;
    GoogleFonts.config.allowRuntimeFetching = false;
    addTearDown(
      () => GoogleFonts.config.allowRuntimeFetching = previousFontFetching,
    );
    await tester.runAsync(installTestFonts);
    final catalog = Completer<DiscoverCatalogSnapshot>();
    final manager = DiscoverTabManager(
      catalogService: _FakeCatalogService(pendingSnapshot: catalog.future),
      permissionService: DappPermissionService(),
      storage: DiscoverTabStorage(secureStore: _MemorySecureStore()),
    );
    addTearDown(manager.dispose);
    var overviewClosed = false;

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: DiscoverTabOverview(
            manager: manager,
            onDone: () => overviewClosed = true,
            onLimitReached: () => fail('Unexpected tab limit'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('New tab'));
    await tester.pump();
    expect(manager.activeIndex, 1);
    final closedWhileLoading = overviewClosed;
    manager.closeTab(manager.activeTabId);
    catalog.complete(
      DiscoverCatalogSnapshot(dapps: const [], fetchedAt: DateTime.utc(2026)),
    );
    await tester.pump(const Duration(milliseconds: 350));

    expect(closedWhileLoading, isTrue);
  });

  test('enforces five live tabs and selects each new tab', () async {
    final manager = await _manager(_MemorySecureStore());
    addTearDown(manager.dispose);

    for (var index = 0; index < 4; index++) {
      final added = await manager.addTab();
      expect(added, isNotNull);
      expect(manager.activeTabId, added!.id);
    }

    expect(manager.tabCount, 5);
    expect(manager.canAddTab, isFalse);
    expect(await manager.addTab(), isNull);
  });

  test('closing the active tab selects the nearest remaining tab', () async {
    final manager = await _manager(_MemorySecureStore());
    addTearDown(manager.dispose);
    final second = await manager.addTab();
    final third = await manager.addTab();
    expect(manager.activeTabId, third!.id);

    manager.closeTab(third.id);

    expect(manager.tabCount, 2);
    expect(manager.activeTabId, second!.id);
  });

  test('restores URLs, titles, and the active tab', () async {
    final secureStore = _MemorySecureStore();
    final first = await _manager(secureStore);
    first.activeTab.sessionController.restoreBrowsing(
      'https://example.com/tasks',
      title: 'Tasks',
    );
    final secondTab = await first.addTab();
    secondTab!.sessionController.restoreBrowsing(
      'https://example.org/airdrop',
      title: 'Airdrop',
    );
    await Future<void>.delayed(const Duration(milliseconds: 450));
    first.dispose();

    final restored = await _manager(secureStore);
    addTearDown(restored.dispose);

    expect(restored.tabCount, 2);
    expect(
      restored.activeTab.sessionController.currentUri.toString(),
      'https://example.org/airdrop',
    );
    expect(restored.activeTab.sessionController.pageTitle, 'Airdrop');
    final otherTab = restored.tabs.first;
    expect(otherTab.sessionController.snapshot, isNull);
    restored.selectTab(otherTab.id);
    await Future<void>.delayed(Duration.zero);
    expect(otherTab.sessionController.snapshot, isNotNull);
  });

  test(
    'history is shared and persists visits from newly opened tabs',
    () async {
      final store = _MemorySecureStore();
      final manager = await _manager(store);
      addTearDown(manager.dispose);
      final first = manager.activeTab;
      first.sessionController.openManualInput('https://example.com/first');
      final second = (await manager.addTab())!;
      second.sessionController.openManualInput('https://example.org/second');
      const expected = [
        'https://example.org/second',
        'https://example.com/first',
      ];
      expect(
        first.sessionController.history.map((entry) => entry.url),
        expected,
      );
      await Future<void>.delayed(Duration.zero);
      final restored = await _manager(store);
      addTearDown(restored.dispose);
      expect(
        restored.activeTab.sessionController.history.map((entry) => entry.url),
        expected,
      );
    },
  );

  test('visits during history restoration retain saved visits', () async {
    final store = _MemorySecureStore();
    final first = await _manager(store);
    first.activeTab.sessionController.openManualInput(
      'https://example.com/old',
    );
    await Future<void>.delayed(Duration.zero);
    first.dispose();
    final oldHistory = store.values.entries.singleWhere(
      (entry) => entry.key.startsWith('discover_browser_history_v1_'),
    );
    store.pendingHistoryRead = Completer<String?>();
    final manager = DiscoverTabManager(
      catalogService: _FakeCatalogService(),
      permissionService: DappPermissionService(),
      storage: DiscoverTabStorage(secureStore: store),
    );
    addTearDown(manager.dispose);
    final initialize = manager.initialize(scopeKey: '0xabc');
    await store.historyReadStarted.future;
    manager.activeTab.sessionController.openManualInput(
      'https://example.org/new',
    );
    await Future<void>.delayed(Duration.zero);
    final storedDuringRead = store.values[oldHistory.key];
    store.pendingHistoryRead!.complete(oldHistory.value);
    await initialize;
    await Future<void>.delayed(Duration.zero);

    expect(storedDuringRead, oldHistory.value);
    final entries = jsonDecode(store.values[oldHistory.key]!) as List<dynamic>;
    expect(entries.map((entry) => entry['url']), [
      'https://example.org/new',
      'https://example.com/old',
    ]);
  });

  test('storage drops malformed tabs and caps restored data', () async {
    final secureStore = _MemorySecureStore();
    final tabs = List.generate(
      7,
      (index) => <String, Object?>{
        'id': 'tab-$index',
        'url': 'https://example.com/$index',
        'title': 'Tab $index',
      },
    )..insert(0, <String, Object?>{'id': '', 'url': 'javascript:alert(1)'});
    await secureStore.write(
      key: 'discover_tabs_v1_MHhhYmM=',
      value: jsonEncode(<String, Object?>{
        'version': 1,
        'activeTabId': 'missing',
        'tabs': tabs,
      }),
    );

    final snapshot = await DiscoverTabStorage(
      secureStore: secureStore,
    ).load(maxTabs: 5, scopeKey: '0xabc');

    expect(snapshot, isNotNull);
    expect(snapshot!.tabs.length, 5);
    expect(snapshot.activeTabId, snapshot.tabs.first.id);

    expect(
      await DiscoverTabStorage(
        secureStore: secureStore,
      ).load(maxTabs: 5, scopeKey: '0xdef'),
      isNull,
    );
  });
}
