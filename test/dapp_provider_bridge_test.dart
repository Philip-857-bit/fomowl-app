import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:fomowl_wallet/features/discover/browser/browser_session_controller.dart';
import 'package:fomowl_wallet/features/discover/catalog/discover_catalog_snapshot.dart';
import 'package:fomowl_wallet/features/discover/catalog/discover_dapp_entry.dart';
import 'package:fomowl_wallet/features/discover/provider/dapp_provider_bridge.dart';
import 'package:fomowl_wallet/features/discover/provider/discover_provider_approval_request.dart';
import 'package:fomowl_wallet/models/chain.dart';
import 'package:fomowl_wallet/models/wallet_account.dart';
import 'package:fomowl_wallet/services/blockchain_service.dart';
import 'package:fomowl_wallet/services/rpc_service.dart';
import 'package:fomowl_wallet/services/storage_service.dart';
import 'package:fomowl_wallet/services/wallet_service.dart';

import '../test_support/discover/fake_blockchain_service.dart';
import '../test_support/discover/fake_dapp_permission_service.dart';
import '../test_support/discover/fake_discover_catalog_service.dart';
import '../test_support/discover/fake_rpc_service.dart';
import '../test_support/discover/fake_wallet_service.dart';

class _DelayedPermissions extends FakeDappPermissionService {
  final lookupStarted = Completer<void>();
  final approval = Completer<bool>();

  @override
  Future<bool> hasConnectionApproval(String origin, String walletAddress) {
    lookupStarted.complete();
    return approval.future;
  }
}

class _ProviderWalletStorage extends StorageService {
  static const address = '0xbF75A6D2F5824A42b0BF946c15580A5f504c8c5F';
  static const solana = 'test-solana-address';
  static const tron = 'test-tron-address';

  int addressReads = 0;
  int accountListReads = 0;
  bool hasAccountRecord = true;

  @override
  Future<String?> getWalletAddress() async {
    addressReads++;
    return address;
  }

  @override
  Future<List<WalletAccount>> getWalletAccounts() async {
    accountListReads++;
    return [
      if (hasAccountRecord)
        WalletAccount(
          address: address.toLowerCase(),
          name: 'Test wallet',
          origin: WalletOrigin.imported,
          createdAt: DateTime.utc(2026),
          addressesByFamily: const {
            ChainFamily.solana: solana,
            ChainFamily.tron: tron,
          },
        ),
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  DiscoverDappEntry entryForTestDapp({
    String id = 'test-dapp',
    String origin = 'https://app.example',
    List<int> supportedChainIds = const [1],
  }) {
    return DiscoverDappEntry(
      id: id,
      slug: id,
      origin: origin,
      launchUrl: origin,
      title: 'Test DApp',
      subtitle: 'Harness',
      logoUrl: null,
      heroImageUrl: null,
      badgeText: 'TEST',
      categories: const ['test'],
      supportedChainIds: supportedChainIds,
      featuredRank: 1,
      trendingRank: 1,
      isActive: true,
      createdAt: '2026-03-28T00:00:00Z',
      updatedAt: '2026-03-28T00:00:00Z',
    );
  }

  Future<BrowserSessionController> controllerForEntry(
    DiscoverDappEntry entry,
  ) async {
    final controller = BrowserSessionController(
      catalogService: FakeDiscoverCatalogService(
        snapshot: DiscoverCatalogSnapshot(
          dapps: [entry],
          fetchedAt: DateTime.now().toUtc(),
        ),
      ),
    );
    await controller.loadCatalog();
    controller.openDapp(entry);
    return controller;
  }

  Future<BuildContext> pumpBridgeHarness(
    WidgetTester tester, {
    required BlockchainService blockchainService,
    required RpcService rpcService,
  }) async {
    late BuildContext capturedContext;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BlockchainService>.value(
            value: blockchainService,
          ),
          ChangeNotifierProvider<RpcService>.value(value: rpcService),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              capturedContext = context;
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      ),
    );
    await tester.pump();
    return capturedContext;
  }

  group('DappProviderBridge', () {
    test(
      'provider state reads the active address and account list once',
      () async {
        final entry = entryForTestDapp();
        final controller = await controllerForEntry(entry);
        addTearDown(controller.dispose);
        final permissions = FakeDappPermissionService();
        await permissions.grantConnectionApproval(
          entry.origin,
          _ProviderWalletStorage.address,
        );
        final storage = _ProviderWalletStorage();
        final bridge = DappProviderBridge(
          sessionController: controller,
          permissionService: permissions,
          walletService: WalletService(storageService: storage),
        );

        final script = await bridge.buildProviderStateSyncScript(
          chainId: 1,
          origin: entry.origin,
        );

        expect(
          script,
          contains('_setAccounts(["${_ProviderWalletStorage.address}"])'),
        );
        expect(
          script,
          contains('const pk = "${_ProviderWalletStorage.solana}"'),
        );
        expect(
          script,
          contains('defaultAddress.base58 = "${_ProviderWalletStorage.tron}"'),
        );
        expect(storage.addressReads, 1);
        expect(storage.accountListReads, 1);
      },
    );

    test(
      'provider state respects origin approval for an address-only wallet',
      () async {
        final entry = entryForTestDapp();
        final controller = await controllerForEntry(entry);
        addTearDown(controller.dispose);
        final permissions = FakeDappPermissionService();
        await permissions.grantConnectionApproval(
          entry.origin,
          _ProviderWalletStorage.address,
        );
        final bridge = DappProviderBridge(
          sessionController: controller,
          permissionService: permissions,
          walletService: WalletService(
            storageService: _ProviderWalletStorage()..hasAccountRecord = false,
          ),
        );

        final approved = await bridge.buildProviderStateSyncScript(
          chainId: 1,
          origin: entry.origin,
        );
        final unapproved = await bridge.buildProviderStateSyncScript(
          chainId: 1,
          origin: 'https://other.example',
        );
        expect(
          approved,
          contains('_setAccounts(["${_ProviderWalletStorage.address}"])'),
        );
        expect(unapproved, contains('_setAccounts([])'));
        expect(approved, contains('const pk = ""'));
        expect(approved, contains('defaultAddress.base58 = ""'));
      },
    );

    test(
      'provider injection script announces Owllet and legacy providers',
      () async {
        final bridge = DappProviderBridge(
          sessionController: BrowserSessionController(
            catalogService: FakeDiscoverCatalogService(
              snapshot: DiscoverCatalogSnapshot(
                dapps: const <DiscoverDappEntry>[],
                fetchedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
              ),
            ),
          ),
          permissionService: FakeDappPermissionService(),
          walletService: FakeWalletService(),
        );
        final script = await bridge.providerInjectionScript();

        expect(script, contains('eip6963:announceProvider'));
        expect(script, contains('window.web3.currentProvider'));
        expect(script, contains("name: 'Owllet'"));
        expect(script, contains('isMetaMask = true'));
      },
    );

    test('adding a chain must not spoof the injected provider network', () async {
      final bridge = DappProviderBridge(
        sessionController: BrowserSessionController(
          catalogService: FakeDiscoverCatalogService(
            snapshot: DiscoverCatalogSnapshot(
              dapps: const <DiscoverDappEntry>[],
              fetchedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
            ),
          ),
        ),
        permissionService: FakeDappPermissionService(),
        walletService: FakeWalletService(),
      );
      final script = await bridge.providerInjectionScript();
      // EIP-3085 adds a network; only a successful EIP-3326 switch
      // changes the selected chain and emits chainChanged.
      expect(
        script,
        isNot(
          contains(
            "payload.method === 'wallet_switchEthereumChain' || payload.method === 'wallet_addEthereumChain'",
          ),
        ),
      );
      expect(
        script,
        contains("payload.method === 'wallet_switchEthereumChain'"),
      );
    });

    for (final change in [
      'tab switch',
      'cross-origin navigation',
      'cross-origin navigation with a prompt open',
    ]) {
      testWidgets('connection approval is suppressed after $change', (
        tester,
      ) async {
        final entry = entryForTestDapp();
        final controller = await controllerForEntry(entry);
        addTearDown(controller.dispose);
        var visible = true;
        controller.setApprovalVisibilityCheck(() => visible);
        final context = await pumpBridgeHarness(
          tester,
          blockchainService: FakeBlockchainService(),
          rpcService: FakeRpcService(),
        );
        final permissions = _DelayedPermissions();
        var promptCount = 0;
        final promptOpened = Completer<void>();
        final promptResult = Completer<bool>();
        final bridge = DappProviderBridge(
          sessionController: controller,
          permissionService: permissions,
          walletService: FakeWalletService(),
          approvalHandler: (_, _) async {
            promptCount++;
            promptOpened.complete();
            return promptResult.future;
          },
        );
        final request = bridge.handleRequest(
          context: context,
          origin: entry.origin,
          payload: const {'method': 'eth_requestAccounts'},
          evaluateJavaScript: (_) async {},
        );
        await permissions.lookupStarted.future;
        final promptIsOpen = change.endsWith('with a prompt open');
        if (promptIsOpen) {
          permissions.approval.complete(false);
          await promptOpened.future;
        }
        if (change == 'tab switch') {
          visible = false;
        } else {
          controller.openManualInput('https://other.example');
        }
        if (!promptIsOpen) permissions.approval.complete(false);
        promptResult.complete(true);
        final response = await request;

        expect(promptCount, promptIsOpen ? 1 : 0);
        expect(response['error']['code'], 4001);
      });
    }

    testWidgets('eth_requestAccounts returns 4001 when approval is rejected', (
      tester,
    ) async {
      final entry = entryForTestDapp(
        origin: 'https://app.example',
        supportedChainIds: [1],
      );
      final controller = await controllerForEntry(entry);
      final context = await pumpBridgeHarness(
        tester,
        blockchainService: FakeBlockchainService(),
        rpcService: FakeRpcService(),
      );
      final bridge = DappProviderBridge(
        sessionController: controller,
        permissionService: FakeDappPermissionService(),
        walletService: FakeWalletService(),
        approvalHandler:
            (
              BuildContext context,
              DiscoverProviderApprovalRequest request,
            ) async => false,
      );

      final response = await bridge.handleRequest(
        context: context,
        origin: entry.origin,
        payload: const {'method': 'eth_requestAccounts', 'params': []},
        evaluateJavaScript: (_) async {},
      );

      expect(response['error']['code'], 4001);
    });

    testWidgets(
      'wallet_switchEthereumChain switches active chain when approved',
      (tester) async {
        final entry = entryForTestDapp(
          origin: 'https://app.example',
          supportedChainIds: [1, 56],
        );
        final controller = await controllerForEntry(entry);
        final blockchainService = FakeBlockchainService();
        final context = await pumpBridgeHarness(
          tester,
          blockchainService: blockchainService,
          rpcService: FakeRpcService(),
        );
        final bridge = DappProviderBridge(
          sessionController: controller,
          permissionService: FakeDappPermissionService(),
          walletService: FakeWalletService(),
          approvalHandler:
              (
                BuildContext context,
                DiscoverProviderApprovalRequest request,
              ) async => true,
        );

        final response = await bridge.handleRequest(
          context: context,
          origin: entry.origin,
          payload: const {
            'method': 'wallet_switchEthereumChain',
            'params': [
              {'chainId': '0x38'},
            ],
          },
          evaluateJavaScript: (_) async {},
        );

        expect(response['result'], isNull);
        expect(blockchainService.activeChain.chainId, 56);
      },
    );

    testWidgets('wallet_switchEthereumChain supports newly added EVM chains', (
      tester,
    ) async {
      const chainIds = [25, 169, 1088, 1329, 5042, 98866];
      final entry = entryForTestDapp(
        origin: 'https://app.example',
        supportedChainIds: chainIds,
      );
      final controller = await controllerForEntry(entry);
      final blockchainService = FakeBlockchainService();
      final context = await pumpBridgeHarness(
        tester,
        blockchainService: blockchainService,
        rpcService: FakeRpcService(),
      );
      final bridge = DappProviderBridge(
        sessionController: controller,
        permissionService: FakeDappPermissionService(),
        walletService: FakeWalletService(),
        approvalHandler:
            (
              BuildContext context,
              DiscoverProviderApprovalRequest request,
            ) async => true,
      );

      for (final chainId in chainIds) {
        final response = await bridge.handleRequest(
          context: context,
          origin: entry.origin,
          payload: {
            'method': 'wallet_switchEthereumChain',
            'params': [
              {'chainId': '0x${chainId.toRadixString(16)}'},
            ],
          },
          evaluateJavaScript: (_) async {},
        );

        expect(response['result'], isNull, reason: 'chain $chainId');
        expect(
          blockchainService.activeChain.chainId,
          chainId,
          reason: 'chain $chainId',
        );
      }
    });

    testWidgets('wallet_addEthereumChain rejects non-https RPC URLs', (
      tester,
    ) async {
      final entry = entryForTestDapp(
        origin: 'https://app.example',
        supportedChainIds: [11155111],
      );
      final controller = await controllerForEntry(entry);
      final context = await pumpBridgeHarness(
        tester,
        blockchainService: FakeBlockchainService(),
        rpcService: FakeRpcService(),
      );
      final bridge = DappProviderBridge(
        sessionController: controller,
        permissionService: FakeDappPermissionService(),
        walletService: FakeWalletService(),
        approvalHandler:
            (
              BuildContext context,
              DiscoverProviderApprovalRequest request,
            ) async => true,
      );

      final response = await bridge.handleRequest(
        context: context,
        origin: entry.origin,
        payload: const {
          'method': 'wallet_addEthereumChain',
          'params': [
            {
              'chainId': '0xaa36a7',
              'chainName': 'Sepolia',
              'rpcUrls': ['http://localhost:8545'],
              'blockExplorerUrls': ['https://sepolia.etherscan.io'],
              'nativeCurrency': {'symbol': 'ETH'},
            },
          ],
        },
        evaluateJavaScript: (_) async {},
      );

      expect(response['error']['code'], -32602);
      expect(
        response['error']['message'],
        contains('At least one HTTPS RPC URL is required'),
      );
    });

    testWidgets('wallet_addEthereumChain adds a verified custom chain', (
      tester,
    ) async {
      final entry = entryForTestDapp(
        origin: 'https://app.example',
        supportedChainIds: [11155111],
      );
      final controller = await controllerForEntry(entry);
      final blockchainService = FakeBlockchainService();
      final context = await pumpBridgeHarness(
        tester,
        blockchainService: blockchainService,
        rpcService: FakeRpcService(
          chainIdsByUrl: const {'https://rpc.sepolia.test': 11155111},
        ),
      );
      final bridge = DappProviderBridge(
        sessionController: controller,
        permissionService: FakeDappPermissionService(),
        walletService: FakeWalletService(),
        approvalHandler:
            (
              BuildContext context,
              DiscoverProviderApprovalRequest request,
            ) async => true,
      );

      final response = await bridge.handleRequest(
        context: context,
        origin: entry.origin,
        payload: const {
          'method': 'wallet_addEthereumChain',
          'params': [
            {
              'chainId': '0xaa36a7',
              'chainName': 'Sepolia',
              'rpcUrls': ['https://rpc.sepolia.test'],
              'blockExplorerUrls': ['https://sepolia.etherscan.io'],
              'nativeCurrency': {'symbol': 'ETH'},
            },
          ],
        },
        evaluateJavaScript: (_) async {},
      );

      expect(response['result'], isNull);
      expect(
        blockchainService.allChains.any((chain) => chain.chainId == 11155111),
        isTrue,
      );
    });

    testWidgets('personal_sign rejects when no param matches active wallet', (
      tester,
    ) async {
      final entry = entryForTestDapp(
        origin: 'https://app.example',
        supportedChainIds: [1],
      );
      final controller = await controllerForEntry(entry);
      final context = await pumpBridgeHarness(
        tester,
        blockchainService: FakeBlockchainService(),
        rpcService: FakeRpcService(),
      );
      final bridge = DappProviderBridge(
        sessionController: controller,
        permissionService: FakeDappPermissionService(),
        walletService: FakeWalletService(),
        approvalHandler:
            (
              BuildContext context,
              DiscoverProviderApprovalRequest request,
            ) async => true,
      );

      final response = await bridge.handleRequest(
        context: context,
        origin: entry.origin,
        payload: const {
          'method': 'personal_sign',
          'params': [
            '0x68656c6c6f',
            '0x0000000000000000000000000000000000000001',
          ],
        },
        evaluateJavaScript: (_) async {},
      );

      expect(response['error']['code'], -32602);
      expect(response['error']['message'], contains('active wallet'));
    });

    testWidgets(
      'personal_sign preserves OpenSea hex payload for the native signer',
      (tester) async {
        final entry = entryForTestDapp(
          origin: 'https://opensea.io',
          supportedChainIds: [1],
        );
        final controller = await controllerForEntry(entry);
        final walletService = FakeWalletService();
        final context = await pumpBridgeHarness(
          tester,
          blockchainService: FakeBlockchainService(),
          rpcService: FakeRpcService(),
        );
        final bridge = DappProviderBridge(
          sessionController: controller,
          permissionService: FakeDappPermissionService(),
          walletService: walletService,
          approvalHandler:
              (
                BuildContext context,
                DiscoverProviderApprovalRequest request,
              ) async => true,
          authVerifier: (context, {reason}) async => true,
        );
        const payload = '0x5369676e20696e20746f204f70656e536561';

        final response = await bridge.handleRequest(
          context: context,
          origin: entry.origin,
          payload: {
            'method': 'personal_sign',
            'params': [payload, walletService.walletAddress],
          },
          evaluateJavaScript: (_) async {},
        );

        expect(response['result'], walletService.messageSignature);
        expect(walletService.lastSignedMessage, payload);
      },
    );

    testWidgets('eth_signTypedData_v4 accepts structured map payloads', (
      tester,
    ) async {
      final entry = entryForTestDapp(
        origin: 'https://app.example',
        supportedChainIds: [1],
      );
      final controller = await controllerForEntry(entry);
      final walletService = FakeWalletService();
      final context = await pumpBridgeHarness(
        tester,
        blockchainService: FakeBlockchainService(),
        rpcService: FakeRpcService(),
      );
      final bridge = DappProviderBridge(
        sessionController: controller,
        permissionService: FakeDappPermissionService(),
        walletService: walletService,
        approvalHandler:
            (
              BuildContext context,
              DiscoverProviderApprovalRequest request,
            ) async => true,
        authVerifier: (context, {reason}) async => true,
      );

      final response = await bridge.handleRequest(
        context: context,
        origin: entry.origin,
        payload: {
          'method': 'eth_signTypedData_v4',
          'params': [
            '0xbF75A6D2F5824A42b0BF946c15580A5f504c8c5F',
            {
              'types': {
                'EIP712Domain': [
                  {'name': 'name', 'type': 'string'},
                ],
                'Mail': [
                  {'name': 'contents', 'type': 'string'},
                ],
              },
              'primaryType': 'Mail',
              'domain': {'name': 'Test DApp'},
              'message': {'contents': 'Hello'},
            },
          ],
        },
        evaluateJavaScript: (_) async {},
      );

      expect(response['result'], isNotNull);
      expect(walletService.lastTypedData, contains('"primaryType":"Mail"'));
    });

    testWidgets('eth_sendTransaction rejects a non-active from address', (
      tester,
    ) async {
      final entry = entryForTestDapp(
        origin: 'https://app.example',
        supportedChainIds: [1],
      );
      final controller = await controllerForEntry(entry);
      final context = await pumpBridgeHarness(
        tester,
        blockchainService: FakeBlockchainService(),
        rpcService: FakeRpcService(),
      );
      final bridge = DappProviderBridge(
        sessionController: controller,
        permissionService: FakeDappPermissionService(),
        walletService: FakeWalletService(),
        approvalHandler:
            (
              BuildContext context,
              DiscoverProviderApprovalRequest request,
            ) async => true,
      );

      final response = await bridge.handleRequest(
        context: context,
        origin: entry.origin,
        payload: const {
          'method': 'eth_sendTransaction',
          'params': [
            {
              'from': '0x0000000000000000000000000000000000000001',
              'to': '0x0000000000000000000000000000000000000002',
            },
          ],
        },
        evaluateJavaScript: (_) async {},
      );

      expect(response['error']['code'], 4100);
      expect(response['error']['message'], contains('active wallet'));
    });

    testWidgets('eth_sendTransaction uses resolved RPC URL fallback', (
      tester,
    ) async {
      final entry = entryForTestDapp(
        origin: 'https://app.example',
        supportedChainIds: [1],
      );
      final controller = await controllerForEntry(entry);
      final walletService = FakeWalletService();
      final blockchainService = FakeBlockchainService();
      final context = await pumpBridgeHarness(
        tester,
        blockchainService: blockchainService,
        rpcService: FakeRpcService(
          resolvedUrlsByChainId: const {1: 'https://rpc.fallback.test'},
        ),
      );
      final bridge = DappProviderBridge(
        sessionController: controller,
        permissionService: FakeDappPermissionService(),
        walletService: walletService,
        approvalHandler:
            (
              BuildContext context,
              DiscoverProviderApprovalRequest request,
            ) async => true,
        authVerifier: (context, {reason}) async => true,
      );

      final response = await bridge.handleRequest(
        context: context,
        origin: entry.origin,
        payload: const {
          'method': 'eth_sendTransaction',
          'params': [
            {
              'from': '0xbF75A6D2F5824A42b0BF946c15580A5f504c8c5F',
              'to': '0x0000000000000000000000000000000000000002',
              'value': '0x1',
            },
          ],
        },
        evaluateJavaScript: (_) async {},
      );

      expect(response['result'], isNotNull);
      expect(walletService.lastRpcUrl, 'https://rpc.fallback.test');
      expect(walletService.lastChainId, blockchainService.activeChain.chainId);
    });

    testWidgets(
      'read RPC passthrough skips pre-flight resolveWorkingRpcUrl and disables error retries',
      (tester) async {
        final entry = entryForTestDapp(
          origin: 'https://app.example',
          supportedChainIds: [1],
        );
        final controller = await controllerForEntry(entry);
        final rpcSpy = _SpyPassthroughRpcService();
        final context = await pumpBridgeHarness(
          tester,
          blockchainService: FakeBlockchainService(),
          rpcService: rpcSpy,
        );
        final bridge = DappProviderBridge(
          sessionController: controller,
          permissionService: FakeDappPermissionService(),
          walletService: FakeWalletService(),
        );

        final response = await bridge.handleRequest(
          context: context,
          origin: entry.origin,
          payload: const {'method': 'eth_blockNumber', 'params': []},
          evaluateJavaScript: (_) async {},
        );

        expect(response['result'], '0x1234');
        expect(rpcSpy.resolveCalls, 0);
        expect(rpcSpy.lastMaxRetries, 1);
        expect(rpcSpy.lastRetryOnRpcError, isFalse);
      },
    );

    test(
      'isTransientRpcError distinguishes rate limits from contract reverts',
      () {
        expect(
          RpcService.isTransientRpcError(-32005, 'limit exceeded'),
          isTrue,
        );
        expect(
          RpcService.isTransientRpcError(-32000, 'Too Many Requests'),
          isTrue,
        );
        expect(
          RpcService.isTransientRpcError(-32000, 'execution reverted'),
          isFalse,
        );
      },
    );
  });
}

class _SpyPassthroughRpcService extends FakeRpcService {
  int resolveCalls = 0;
  int? lastMaxRetries;
  bool? lastRetryOnRpcError;

  @override
  Future<String> resolveWorkingRpcUrl({
    required int chainId,
    required String primaryRpcUrl,
  }) async {
    resolveCalls++;
    return super.resolveWorkingRpcUrl(
      chainId: chainId,
      primaryRpcUrl: primaryRpcUrl,
    );
  }

  @override
  Future<dynamic> rpcCall({
    required int chainId,
    required String primaryRpcUrl,
    required String method,
    required List<dynamic> params,
    Duration timeout = const Duration(seconds: 10),
    int maxRetries = 3,
    bool retryOnRpcError = true,
  }) async {
    lastMaxRetries = maxRetries;
    lastRetryOnRpcError = retryOnRpcError;
    return '0x1234';
  }
}
