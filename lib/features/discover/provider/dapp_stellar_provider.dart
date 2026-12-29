import '../../../models/stellar/network.dart';
import '../../../services/storage_service.dart';
import '../../../services/wallet_service.dart';
import '../../../services/walletconnect/wallet_connect_policy.dart';
import '../../../services/walletconnect/wallet_connect_stellar_codec.dart';
import '../permissions/dapp_permission_service.dart';

/// Freighter-compatible Stellar provider (`window.freighterApi` and
/// `window.owlletStellar`) for the Discover in-app browser.
///
/// Only public `G...` addresses leave storage. Arbitrary XDR signing fails
/// closed unless an explicit [StellarXdrSigner] is provided.
class DappStellarProvider {
  const DappStellarProvider._();

  static const Set<String> methods = {
    'stellar_isConnected',
    'stellar_isAllowed',
    'stellar_setAllowed',
    'stellar_getAddress',
    'stellar_getPublicKey',
    'stellar_getNetwork',
    'stellar_getNetworkDetails',
    'stellar_signTransaction',
  };

  static const Set<String> interactiveMethods = {
    'stellar_setAllowed',
    'stellar_signTransaction',
  };

  static const String injectionSnippet = '''
  // ── Stellar Provider (Freighter-compatible) ───────────────────────────────
  function _owlletStellarCall(method, params) {
    return callFlutterHandler(method, { method: method, params: params ? [params] : [] })
      .then(function(r) {
        if (r && r.error) {
          const e = new Error(r.error.message || 'Stellar request failed.');
          e.code = r.error.code;
          throw e;
        }
        return r ? r.result : null;
      });
  }
  const _owlletStellar = Object.freeze({
    isConnected: function() { return _owlletStellarCall('stellar_isConnected'); },
    isAllowed: function() { return _owlletStellarCall('stellar_isAllowed'); },
    setAllowed: function() { return _owlletStellarCall('stellar_setAllowed'); },
    requestAccess: function() {
      return _owlletStellarCall('stellar_setAllowed')
        .then(function() { return _owlletStellarCall('stellar_getAddress'); });
    },
    getAddress: function() { return _owlletStellarCall('stellar_getAddress'); },
    getPublicKey: function() { return _owlletStellarCall('stellar_getPublicKey'); },
    getNetwork: function() { return _owlletStellarCall('stellar_getNetwork'); },
    getNetworkDetails: function() { return _owlletStellarCall('stellar_getNetworkDetails'); },
    signTransaction: function(xdr, opts) {
      return _owlletStellarCall('stellar_signTransaction', Object.assign({ xdr: xdr }, opts || {}));
    }
  });
  window.freighterApi = _owlletStellar;
  window.owlletStellar = _owlletStellar;
  try { window.dispatchEvent(new CustomEvent('stellar#initialized')); } catch(_) {}
''';

  static Future<Object?> handleMethod({
    required String method,
    required String origin,
    required List<dynamic> params,
    required WalletService walletService,
    required DappPermissionService permissionService,
    StellarXdrSigner? xdrSigner,
    Future<String?> Function(String evmWallet, StellarNetwork network)?
    readStellarAddress,
    Future<bool> Function(String origin)? promptApproval,
  }) async {
    final evmWallet = await walletService.getCurrentWalletAddress();
    final network = _networkFromParams(params);
    final address = await _resolveAddress(
      evmWallet: evmWallet,
      network: network,
      readStellarAddress: readStellarAddress,
    );

    switch (method) {
      case 'stellar_isConnected':
        return {'isConnected': address != null && address.isNotEmpty};
      case 'stellar_isAllowed':
        if (address == null || address.isEmpty) {
          return {'isAllowed': false};
        }
        final allowed = await permissionService.hasConnectionApproval(
          origin,
          address,
        );
        return {'isAllowed': allowed};
      case 'stellar_setAllowed':
        if (address == null || address.isEmpty) {
          throw const WalletConnectPolicyException(
            4100,
            'No Stellar account is available for this wallet.',
          );
        }
        final alreadyAllowed = await permissionService.hasConnectionApproval(
          origin,
          address,
        );
        if (!alreadyAllowed) {
          final approved = promptApproval != null
              ? await promptApproval(origin)
              : false;
          if (!approved) {
            throw const WalletConnectPolicyException(
              4001,
              'User rejected the Stellar connection request.',
            );
          }
          await permissionService.grantConnectionApproval(origin, address);
        }
        return {'isAllowed': true};
      case 'stellar_getAddress':
      case 'stellar_getPublicKey':
        if (address == null || address.isEmpty) {
          return {'address': '', 'error': 'No Stellar account available.'};
        }
        final allowed = await permissionService.hasConnectionApproval(
          origin,
          address,
        );
        if (!allowed) {
          throw const WalletConnectPolicyException(
            4100,
            'This site is not connected to your Stellar account.',
          );
        }
        return {'address': address};
      case 'stellar_getNetwork':
        return _networkPayload(network);
      case 'stellar_getNetworkDetails':
        final isTestnet = network == StellarNetwork.testnet;
        return {
          ..._networkPayload(network),
          'networkUrl': isTestnet
              ? 'https://horizon-testnet.stellar.org'
              : 'https://horizon.stellar.org',
          'sorobanRpcUrl': isTestnet
              ? 'https://soroban-testnet.stellar.org'
              : 'https://mainnet.sorobanrpc.com',
        };
      case 'stellar_signTransaction':
        if (address == null || address.isEmpty) {
          throw const WalletConnectPolicyException(
            4100,
            'No Stellar account is available for this wallet.',
          );
        }
        final allowed = await permissionService.hasConnectionApproval(
          origin,
          address,
        );
        if (!allowed) {
          throw const WalletConnectPolicyException(
            4100,
            'This site is not connected to your Stellar account.',
          );
        }
        final xdr = WalletConnectStellarCodec.extractXdrPayload(params);
        if (xdrSigner == null) {
          throw const WalletConnectPolicyException(
            4200,
            'Arbitrary Stellar XDR signing is not yet enabled on this device.',
          );
        }
        return xdrSigner(
          xdr: xdr,
          chainId: network.networkKey,
          address: address,
          submit: false,
        );
      default:
        throw const WalletConnectPolicyException(
          4200,
          'Unsupported Stellar provider method.',
        );
    }
  }

  static StellarNetwork _networkFromParams(List<dynamic> params) {
    if (params.isNotEmpty && params.first is Map) {
      final raw = (params.first as Map)['network']?.toString().toLowerCase();
      if (raw == 'testnet' || raw == 'stellar:testnet') {
        return StellarNetwork.testnet;
      }
    }
    return StellarNetwork.pubnet;
  }

  static Map<String, String> _networkPayload(StellarNetwork network) => {
    'network': network == StellarNetwork.testnet ? 'TESTNET' : 'PUBLIC',
    'networkPassphrase': WalletConnectStellarCodec.networkPassphraseForChain(
      network.networkKey,
    ),
  };

  static Future<String?> _resolveAddress({
    required String? evmWallet,
    required StellarNetwork network,
    Future<String?> Function(String evmWallet, StellarNetwork network)?
    readStellarAddress,
  }) async {
    final normalized = evmWallet?.trim().toLowerCase() ?? '';
    if (normalized.isEmpty) return null;
    if (readStellarAddress != null) {
      return readStellarAddress(normalized, network);
    }
    try {
      final store = StorageService().stellarAccounts.publicStore;
      final primary = await store.read(normalized, network);
      if (primary != null) return primary.gAddress;
      final fallbackNetwork = network == StellarNetwork.pubnet
          ? StellarNetwork.testnet
          : StellarNetwork.pubnet;
      final fallback = await store.read(normalized, fallbackNetwork);
      return fallback?.gAddress;
    } catch (_) {
      return null;
    }
  }
}
