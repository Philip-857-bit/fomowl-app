import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:fomowl_wallet/services/seed_account_activity_service.dart';

/// Answers every provider as unused unless a test overrides it.
SeedAccountActivityService service({
  String Function(Uri url, String method)? evm,
  List<Object> solana = const [],
  List<Object> tron = const [],
  bool tronDown = false,
  double tokenBalance = 0,
  http.Response? portfolio,
}) => SeedAccountActivityService(
  client: MockClient((request) async {
    final path = request.url.path;
    if (request.url.host.contains('trongrid')) {
      return tronDown
          ? http.Response('', 429)
          : http.Response(jsonEncode({'data': tron}), 200);
    }
    if (path.contains('/portfolio/')) {
      expect(request.url.queryParameters, isNot(contains('chains')));
      if (portfolio != null) return portfolio;
      return http.Response(
        jsonEncode({
          'sections': [
            {
              'tokens': [
                {'balance': tokenBalance},
              ],
            },
          ],
        }),
        200,
      );
    }
    final method = (jsonDecode(request.body) as Map)['method'] as String;
    final result = method.startsWith('eth_')
        ? evm?.call(request.url, method) ?? '0x0'
        : solana;
    return http.Response(jsonEncode({'result': result}), 200);
  }),
);

Future<bool> check(SeedAccountActivityService service) => service.hasActivity(
  evmAddress: '0x0000000000000000000000000000000000000001',
  solanaAddress: 'solana',
  tronAddress: 'tron',
);

void main() {
  test('an account with no activity anywhere is unused', () async {
    expect(await check(service()), isFalse);
  });

  test('a receive-only balance on a non-Ethereum chain counts', () async {
    final activity = service(
      evm: (url, method) =>
          url.path.contains('/56/') && method == 'eth_getBalance'
          ? '0x1'
          : '0x0',
    );
    expect(await check(activity), isTrue);
  });

  test('Solana, TRON and token-only activity count', () async {
    expect(await check(service(solana: [{}])), isTrue);
    expect(await check(service(tron: [{}])), isTrue);
    expect(await check(service(tokenBalance: 5)), isTrue);
  });

  test('a failed provider is reported instead of read as unused', () async {
    await expectLater(check(service(tronDown: true)), throwsStateError);
  });

  test('an incomplete or failed token lookup is retried later', () async {
    for (final response in [
      http.Response('', 502),
      http.Response(
        jsonEncode({
          'sections': [],
          'chainsPending': [56],
        }),
        200,
      ),
      http.Response(jsonEncode({'sections': [], 'partialFailure': true}), 200),
    ]) {
      await expectLater(check(service(portfolio: response)), throwsStateError);
    }
  });

  test('a disabled portfolio service does not stall discovery', () async {
    final disabled = http.Response(
      jsonEncode({'message': 'Portfolio discovery is currently disabled.'}),
      503,
    );
    expect(await check(service(portfolio: disabled)), isFalse);
  });
}
