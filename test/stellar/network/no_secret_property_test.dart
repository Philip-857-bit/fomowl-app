import 'dart:convert';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:fomowl_wallet/models/stellar/account.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/services/stellar/network/stellar_http_transport.dart';
import 'package:fomowl_wallet/services/stellar/network/stellar_error_mapper.dart';
import 'package:fomowl_wallet/services/stellar/network/endpoints/account_client.dart';
import 'package:fomowl_wallet/services/stellar/network/endpoints/meta_client.dart';
import 'package:fomowl_wallet/services/stellar/network/endpoints/transaction_client.dart';
import 'package:fomowl_wallet/services/wallet_backend_auth_service.dart';
import 'contract_test.dart' show fixtures;

const wallet = '0x9858EfFD232B4033E47d90003D41EC34EcaEda94';
const account = 'GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6';
const network = StellarNetwork.testnet;

class _Auth extends Fake implements WalletBackendAuthService {
  int calls = 0;
  @override
  Future<String> ensureWalletSession(String address) async {
    calls++;
    return 'session';
  }
}

void main() {
  final rows = fixtures();
  final found = rows.firstWhere((r) => r['id'] == 'account_found_complete');
  final submit = rows.firstWhere(
    (r) =>
        r['operationId'] == 'postSubmit' &&
        r['status'] == 200 &&
        r['expect'] == 'conforms',
  );
  late _Auth auth;
  late List<http.Request> sent;
  var now = DateTime.utc(2026);
  setUp(() {
    auth = _Auth();
    sent = [];
  });
  StellarHttpTransport client(
    http.Response Function(http.Request) reply, {
    EnvelopeVerifier? verify,
  }) => StellarHttpTransport(
    wallet,
    allowed: (_, _) => true,
    auth: auth,
    clock: () => now,
    verify: verify,
    client: MockClient((req) async {
      sent.add(req);
      return reply(req);
    }),
  );

  // Feature: stellar-native-integration, Property 33
  test(
    '256 generated secret-bearing requests fail before auth and transport',
    () async {
      final c = client((_) => throw StateError('unexpected send'));
      final rng = Random(33);
      for (var i = 0; i < 256; i++) {
        final secret =
            'S${List.generate(55, (_) => String.fromCharCode(65 + rng.nextInt(26))).join()}';
        final key = [
          'seed',
          'mnemonic',
          'recoveryPhrase',
          'privateKey',
          'wrappingKey',
          'vault',
          'secretKey',
        ][i % 7];
        await expectLater(
          c.call(
            network,
            'postAccount',
            fields: {'accountId': account, key: secret},
          ),
          throwsFormatException,
        );
        await expectLater(
          c.history(network, account, cursor: secret),
          throwsFormatException,
        );
      }
      expect(auth.calls, 0);
      expect(sent, isEmpty);
    },
  );
  test(
    'account reads share one authenticated flight and decode exact balances',
    () async {
      final c = client((_) => http.Response(jsonEncode(found['body']), 200));
      final responses = await Future.wait([
        c.account(network, account),
        c.account(network, account),
      ]);
      expect(sent, hasLength(1));
      expect(
        sent.single.url.path,
        endsWith('/networks/stellar:testnet/stellar/v1/account'),
      );
      expect(sent.single.headers['authorization'], 'Bearer session');
      expect(sent.single.followRedirects, isFalse);
      expect(jsonDecode(sent.single.body), {
        'walletAddress': wallet.toLowerCase(),
        'accountId': account,
      });
      expect(
        (responses.first as ActiveStellarAccount).balances.first.balance,
        BigInt.from(250000000),
      );
    },
  );
  test(
    'legacy rate limits gate all later requests and public reads omit auth',
    () async {
      final c = client(
        (_) => http.Response(
          jsonEncode({
            'error': 'Rate limit exceeded',
            'message': 'Please retry in 7 seconds.',
          }),
          429,
          headers: {'Retry-After': '7'},
        ),
      );
      final limited = throwsA(
        isA<StellarGatewayError>().having(
          (e) => e.retryAfterSeconds,
          'seconds',
          7,
        ),
      );
      await expectLater(c.fees(network), limited);
      await expectLater(c.transaction(network, 'a' * 64), limited);
      expect(sent, hasLength(1));
      expect(sent.first.headers.containsKey('authorization'), isFalse);
      now = now.add(const Duration(seconds: 7));
      await expectLater(c.assets(network), limited);
      expect(sent, hasLength(2));
    },
  );
  test(
    'no unverified relay, redirect, automatic retry or disclosure on failure',
    () async {
      final request = submit['request'] as Map<String, dynamic>;
      final off = client((_) => throw StateError('unexpected send'));
      await expectLater(
        off.call(network, 'postSubmit', fields: request),
        throwsA(isA<StellarGatewayError>()),
      );
      expect(sent, isEmpty);
      final c = client(
        (_) => throw Exception('secret transport failure'),
        verify: (n, xdr) async => request['expectedTransactionHash'],
      );
      await expectLater(
        c.call(network, 'postSubmit', fields: request),
        throwsA(
          isA<StellarGatewayError>()
              .having((e) => e.uncertain, 'uncertain', true)
              .having((e) => e.toString(), 'safe', isNot(contains('secret'))),
        ),
      );
      expect(sent, hasLength(1));
      expect(sent.single.followRedirects, isFalse);
    },
  );
  test(
    'different network and wallet sessions cannot coalesce or reuse responses',
    () async {
      final row = rows.firstWhere(
        (r) => r['operationId'] == 'getLedger' && r['expect'] == 'conforms',
      );
      final c = client((_) => http.Response(jsonEncode(row['body']), 200));
      final expected = StellarNetwork.tryParse(row['networkKey'])!;
      final other = StellarNetwork.values.firstWhere((n) => n != expected);
      await Future.wait([
        c.ledger(expected).then<void>((_) {}),
        expectLater(c.ledger(other), throwsA(isA<StellarGatewayError>())),
      ]);
      expect(sent, hasLength(2));
      c.dispose();
      await expectLater(
        c.ledger(expected),
        throwsA(isA<StellarGatewayError>()),
      );
    },
  );

  test(
    'all twelve operations use only their declared fields and headers',
    () async {
      final seen = <String>{};
      for (final row in rows) {
        if (row['expect'] != 'conforms' || row['status'] != 200) continue;
        final op = row['operationId'] as String;
        final net = StellarNetwork.tryParse(row['networkKey'])!;
        final fields = row['request'] as Map<String, dynamic>? ?? {};
        final data = row['body'];
        final c = client(
          (_) => http.Response(jsonEncode(data), 200),
          verify: (network, xdr) async {
            if (network != net || xdr != submit['request']['envelopeXdr']) {
              throw const FormatException();
            }
            return submit['request']['expectedTransactionHash'];
          },
        );
        final address = fields['destination'] as String?;
        final destination = address == null
            ? null
            : address.startsWith('M')
            ? StellarDestination.muxed(
                address,
                data['baseAccount'],
                data['muxedId'],
              )
            : StellarDestination.account(address);
        await c.call(net, op, fields: fields, destination: destination);
        seen.add(op);
        final req = sent.last;
        expect(
          req.url.path,
          contains('/networks/${net.networkKey}/stellar/v1/'),
        );
        expect(req.url.hasQuery, isFalse);
        if (op.startsWith('get')) {
          expect(req.body, isEmpty);
          expect(req.headers.containsKey('authorization'), isFalse);
        } else {
          expect(jsonDecode(req.body), {
            ...fields,
            'walletAddress': wallet.toLowerCase(),
          });
          expect(req.headers['authorization'], 'Bearer session');
        }
      }
      expect(seen, hasLength(12));
    },
  );
  test('activity and submit budgets use a rolling minute', () async {
    for (final op in ['postActivity', 'postSubmit']) {
      final sample = rows.firstWhere(
        (r) =>
            r['operationId'] == op &&
            r['status'] == 200 &&
            r['expect'] == 'conforms',
      );
      final c = client(
        (_) => http.Response(jsonEncode(sample['body']), 200),
        verify: (_, _) async => sample['request']['expectedTransactionHash'],
      );
      final limit = op == 'postActivity' ? 10 : 20;
      Future<void> request() async {
        await c.call(network, op, fields: sample['request']);
      }

      for (var i = 0; i < limit; i++) {
        await request();
      }
      await expectLater(
        request(),
        throwsA(
          isA<StellarGatewayError>().having(
            (e) => e.retryAfterSeconds,
            'wait',
            60,
          ),
        ),
      );
      now = now.add(const Duration(minutes: 1));
      await request();
    }
  });
}
