import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/app_environment.dart';
import 'http_client_service.dart';
import 'blockchain/solana_catalog.dart';
import 'blockchain/tron_catalog.dart';

/// Answers "has this derived account ever been used?" for seed recovery.
///
/// Returns `true` on the first positive signal. Returns `false` only when every
/// required check answered; otherwise it throws so the caller retries later.
class SeedAccountActivityService {
  SeedAccountActivityService({
    http.Client? client,
    this.timeout = const Duration(seconds: 10),
  }) : _client = client ?? HttpClientService().client;

  // Fast nonce/balance probes only. Portfolio discovery covers all networks.
  static const _rpcChainIds = [1, 56, 137, 42161, 10, 8453, 43114];

  final http.Client _client;
  final Duration timeout;

  Future<bool> hasActivity({
    required String evmAddress,
    required String solanaAddress,
    required String tronAddress,
  }) async {
    Object? failure;
    Future<bool> guarded(Future<bool> Function() check) async {
      try {
        return await check();
      } catch (_) {
        try {
          return await check();
        } catch (error) {
          failure = error;
          return false;
        }
      }
    }

    final results = await Future.wait([
      for (final chainId in _rpcChainIds)
        guarded(() => _evmUsed(chainId, evmAddress)),
      guarded(() => _solanaUsed(solanaAddress)),
      guarded(() => _tronUsed(tronAddress)),
    ]);
    if (results.contains(true)) return true;
    // Token-only EVM accounts have no nonce and no native balance.
    if (await guarded(() => _evmHoldsTokens(evmAddress))) return true;
    if (failure != null) {
      throw StateError('Account activity check incomplete: $failure');
    }
    return false;
  }

  Future<bool> _evmUsed(int chainId, String address) async {
    for (final method in const ['eth_getTransactionCount', 'eth_getBalance']) {
      final result = await _rpc(
        AppEnvironment.blockchain('/$chainId/rpc'),
        method,
        [address, 'latest'],
      );
      if (result is! String || !result.startsWith('0x')) {
        throw const FormatException('Invalid EVM RPC response');
      }
      if (BigInt.parse(result.substring(2), radix: 16) > BigInt.zero) {
        return true;
      }
    }
    return false;
  }

  Future<bool> _solanaUsed(String address) async {
    final result = await _rpc(
      Uri.parse(SolanaCatalog.mainnet.rpcUrl),
      'getSignaturesForAddress',
      [
        address,
        {'limit': 1},
      ],
    );
    if (result is! List) {
      throw const FormatException('Invalid Solana RPC response');
    }
    return result.isNotEmpty;
  }

  /// TronGrid lists an account only once it has been activated on chain.
  Future<bool> _tronUsed(String address) async {
    final response = await _client
        .get(Uri.parse('${TronCatalog.mainnet.rpcUrl}/v1/accounts/$address'))
        .timeout(timeout);
    final data = _decode(response)['data'];
    if (data is! List) {
      throw const FormatException('Invalid TRON response');
    }
    return data.isNotEmpty;
  }

  /// A disabled portfolio service is skipped so it cannot stall discovery.
  /// Errors and incomplete results throw so the account is checked again.
  Future<bool> _evmHoldsTokens(String address) async {
    final response = await _client
        .get(
          AppEnvironment.blockchain('/portfolio/${address.toLowerCase()}', {
            'sync': 'true',
          }),
        )
        .timeout(timeout * 2);
    if (response.statusCode == 503 && response.body.contains('disabled')) {
      return false;
    }
    final body = _decode(response);
    if (body['source'] == 'disabled') return false;
    final holds = (body['sections'] as List).any(
      (section) => ((section as Map)['tokens'] as List).any(
        (token) => (((token as Map)['balance'] as num?) ?? 0) > 0,
      ),
    );
    if (holds) return true;
    if (body['partialFailure'] == true ||
        ((body['chainsPending'] as List?)?.isNotEmpty ?? false)) {
      throw StateError('Token lookup incomplete');
    }
    return false;
  }

  Future<Object?> _rpc(Uri url, String method, List<Object> params) async {
    final response = await _client
        .post(
          url,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'method': method,
            'params': params,
          }),
        )
        .timeout(timeout);
    final body = _decode(response);
    if (body['error'] != null) throw StateError('RPC error for $method');
    return body['result'];
  }

  Map<String, dynamic> _decode(http.Response response) {
    if (response.statusCode != 200) {
      throw StateError('HTTP ${response.statusCode}');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }
}
