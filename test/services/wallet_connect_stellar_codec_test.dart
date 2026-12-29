import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/features/discover/provider/dapp_stellar_provider.dart';
import 'package:fomowl_wallet/services/walletconnect/wallet_connect_policy.dart';
import 'package:fomowl_wallet/services/walletconnect/wallet_connect_stellar_codec.dart';
import 'package:reown_walletkit/reown_walletkit.dart';

void main() {
  const stellarAddress =
      'GAAZI4TCR3TY5OJHCTJC2A4QSY6CJWJH5IAJTGKIN2ER7LBNVKOCCWN7';

  group('WalletConnectPolicy Stellar namespace', () {
    final stellarNamespaces = <String, Namespace>{
      'stellar': const Namespace(
        chains: [
          WalletConnectPolicy.stellarPubnetChain,
          WalletConnectPolicy.stellarTestnetChain,
        ],
        accounts: [
          '${WalletConnectPolicy.stellarPubnetChain}:$stellarAddress',
          '${WalletConnectPolicy.stellarTestnetChain}:$stellarAddress',
        ],
        methods: ['stellar_signXDR', 'stellar_signAndSubmitXDR'],
        events: [],
      ),
    };

    test('accepts approved stellar:pubnet and stellar:testnet methods', () {
      expect(
        () => WalletConnectPolicy.validateSessionRequest(
          namespaces: stellarNamespaces,
          chainId: WalletConnectPolicy.stellarPubnetChain,
          method: 'stellar_signXDR',
        ),
        returnsNormally,
      );
      expect(
        () => WalletConnectPolicy.validateSessionRequest(
          namespaces: stellarNamespaces,
          chainId: WalletConnectPolicy.stellarTestnetChain,
          method: 'stellar_signAndSubmitXDR',
        ),
        returnsNormally,
      );
      expect(
        WalletConnectPolicy.approvedAddress(
          namespaces: stellarNamespaces,
          chainId: WalletConnectPolicy.stellarPubnetChain,
        ),
        stellarAddress,
      );
    });

    test('EVM session never authorizes Stellar signing', () {
      final evmOnly = <String, Namespace>{
        'eip155': const Namespace(
          chains: ['eip155:1'],
          accounts: ['eip155:1:0x1111111111111111111111111111111111111111'],
          methods: ['personal_sign'],
          events: ['accountsChanged'],
        ),
      };
      expect(
        () => WalletConnectPolicy.validateSessionRequest(
          namespaces: evmOnly,
          chainId: WalletConnectPolicy.stellarPubnetChain,
          method: 'stellar_signXDR',
        ),
        throwsA(
          isA<WalletConnectPolicyException>().having(
            (error) => error.code,
            'code',
            4200,
          ),
        ),
      );
    });
  });

  group('WalletConnectStellarCodec', () {
    test('extracts valid base64 XDR from Map or List params', () {
      final payload = base64Encode(Uint8List.fromList([0, 0, 0, 2, 1, 2, 3, 4]));
      expect(
        WalletConnectStellarCodec.extractXdrPayload({'xdr': payload}),
        payload,
      );
      expect(
        WalletConnectStellarCodec.extractXdrPayload([
          {'xdr': payload},
        ]),
        payload,
      );
      expect(
        WalletConnectStellarCodec.extractXdrPayload([payload]),
        payload,
      );
    });

    test('rejects missing, invalid base64, and oversized XDR payloads', () {
      expect(
        () => WalletConnectStellarCodec.extractXdrPayload(const {}),
        throwsA(
          isA<WalletConnectPolicyException>().having(
            (error) => error.code,
            'code',
            -32602,
          ),
        ),
      );
      expect(
        () => WalletConnectStellarCodec.extractXdrPayload({'xdr': '%%%bad%%%'}),
        throwsA(
          isA<WalletConnectPolicyException>().having(
            (error) => error.code,
            'code',
            -32602,
          ),
        ),
      );
      final oversized = base64Encode(
        Uint8List(WalletConnectStellarCodec.maxXdrBytes + 1),
      );
      expect(
        () => WalletConnectStellarCodec.extractXdrPayload({'xdr': oversized}),
        throwsA(
          isA<WalletConnectPolicyException>().having(
            (error) => error.code,
            'code',
            -32602,
          ),
        ),
      );
    });

    test('formats preview with size and truncated snippet', () {
      final payload = base64Encode(List<int>.filled(32, 7));
      final preview = WalletConnectStellarCodec.formatPreview(
        method: 'stellar_signAndSubmitXDR',
        params: {'xdr': payload},
      );
      expect(preview, contains('Sign & submit Stellar transaction'));
      expect(preview, contains('Size: 32 bytes'));
      expect(preview, contains('...'));
    });

    test('returns network passphrase for pubnet and testnet', () {
      expect(
        WalletConnectStellarCodec.networkPassphraseForChain(
          WalletConnectPolicy.stellarPubnetChain,
        ),
        WalletConnectStellarCodec.pubnetPassphrase,
      );
      expect(
        WalletConnectStellarCodec.networkPassphraseForChain(
          WalletConnectPolicy.stellarTestnetChain,
        ),
        WalletConnectStellarCodec.testnetPassphrase,
      );
    });
  });

  group('DappStellarProvider', () {
    test('exposes Freighter-compatible method surface', () {
      expect(
        DappStellarProvider.methods,
        containsAll([
          'stellar_isConnected',
          'stellar_isAllowed',
          'stellar_setAllowed',
          'stellar_getAddress',
          'stellar_getPublicKey',
          'stellar_getNetwork',
          'stellar_getNetworkDetails',
          'stellar_signTransaction',
        ]),
      );
      expect(
        DappStellarProvider.injectionSnippet,
        contains('window.freighterApi'),
      );
      expect(
        DappStellarProvider.injectionSnippet,
        contains('window.owlletStellar'),
      );
    });
  });
}
