import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../../../config/app_environment.dart';
import '../../../models/stellar/network.dart';
import '../../../models/stellar/values.dart';
import '../../http_client_service.dart';
import '../../wallet_backend_auth_service.dart';
import 'codecs/contract.g.dart';
import 'codecs/contract_codec.dart';
import 'codecs/schema.dart';
import 'stellar_error_mapper.dart';
import 'stellar_request_budget.dart';

typedef EnvelopeVerifier =
    Future<String> Function(StellarNetwork network, String signedEnvelope);
typedef RequestAllowed =
    bool Function(StellarNetwork network, String operation);

/// One transport per wallet session. The session owner supplies live policy
/// checks and the native verifier. Missing verification disables submission.
class StellarHttpTransport {
  final String _identity;
  final http.Client _client;
  final WalletBackendAuthService _auth;
  final RequestAllowed allowed;
  final EnvelopeVerifier? verify;
  final DateTime Function() _clock;
  final Duration timeout;
  final StellarRequestBudget _budget;
  final _reads = <String, Future<Wire>>{};
  final _abort = <Completer<void>>{};
  bool _closed = false;
  bool _discovering = false;

  StellarHttpTransport(
    String identity, {
    required this.allowed,
    this.verify,
    http.Client? client,
    WalletBackendAuthService? auth,
    DateTime Function()? clock,
    StellarRequestBudget? budget,
    this.timeout = const Duration(seconds: 15),
  }) : _identity = _canonicalIdentity(identity),
       _client = client ?? HttpClientService().client,
       _auth = auth ?? WalletBackendAuthService(),
       _clock = clock ?? DateTime.now,
       _budget = budget ?? StellarRequestBudget() {
    requireWire(
      RegExp(r'^0x[0-9a-f]{40}$').hasMatch(_identity) ||
          RegExp(r'^G[A-Z2-7]{55}$').hasMatch(_identity),
    );
  }

  static String _canonicalIdentity(String raw) {
    final trimmed = raw.trim();
    if (RegExp(r'^G[A-Z2-7]{55}$').hasMatch(trimmed)) return trimmed;
    return trimmed.toLowerCase();
  }

  String get walletIdentity => _identity;

  void dispose() {
    _closed = true;
    for (final pending in _abort) {
      if (!pending.isCompleted) pending.complete();
    }
    _reads.clear();
  }

  void _check(StellarNetwork network, String op) {
    if (_closed || !allowed(network, op)) {
      throw const StellarGatewayError('STELLAR_DISABLED');
    }
  }

  Future<Wire> call(
    StellarNetwork network,
    String op, {
    Wire fields = const {},
    StellarDestination? destination,
  }) async {
    _check(network, op);
    final route = stellarRoutes[op];
    requireWire(route != null);
    final post = route['method'] == 'POST';
    final body = <String, dynamic>{
      ...fields,
      if (post) 'walletAddress': _identity,
    };
    validateRequest(op, body);
    final encoded = jsonEncode(body);
    requireWire(
      encoded.length <= 16384 && !RegExp(r'S[A-Z2-7]{55}').hasMatch(encoded),
    );
    if (body['cursor'] != null) {
      requireWire(
        RegExp(r'^[0-9]{1,32}(?:-[0-9]{1,31})?$').hasMatch(body['cursor']),
      );
    }
    if (op == 'postDestination') {
      requireWire(destination?.address == body['destination']);
    }
    final key = '${network.networkKey}/$op/$encoded';
    if (op == 'postSubmit') return _perform(network, op, body, encoded, null);
    if (_reads.containsKey(key)) return _reads[key]!;
    if (op == 'postActivity' && _discovering) {
      throw const StellarGatewayError('STELLAR_BUSY');
    }
    if (op == 'postActivity') _discovering = true;
    final future = _perform(
      network,
      op,
      body,
      post ? encoded : null,
      destination,
    );
    _reads[key] = future;
    try {
      return await future;
    } finally {
      _reads.remove(key);
      if (op == 'postActivity') _discovering = false;
    }
  }

  Future<Wire> _perform(
    StellarNetwork network,
    String op,
    Wire body,
    String? encoded,
    StellarDestination? destination,
  ) async {
    final submit = op == 'postSubmit';
    var dispatched = false;
    try {
      String? hash;
      if (submit) {
        final xdr = body['envelopeXdr'] as String;
        requireWire(
          verify != null &&
              xdr.isNotEmpty &&
              base64Encode(base64Decode(xdr)) == xdr,
        );
        hash = await verify!(network, xdr);
        requireWire(hash == body['expectedTransactionHash']);
      }
      _check(network, op);
      _budget.take(op, _clock());
      final route = stellarRoutes[op];
      final uri = AppEnvironment.blockchain(
        '/networks/${network.networkKey}/stellar/v1${route['path']}',
      );
      final request = http.Request(route['method'], uri);
      request.followRedirects = false;
      if (encoded != null) {
        final token = await _auth.ensureWalletSession(_identity);
        requireWire(token.isNotEmpty);
        request.headers.addAll({
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        });
        request.body = encoded;
      }
      _check(network, op);
      dispatched = true;
      final response = await _send(request);
      final status = response.statusCode;
      final retry = response.headers.entries
          .where((h) => h.key.toLowerCase() == 'retry-after')
          .firstOrNull
          ?.value
          .trim();
      if (retry != null || status == 429) {
        _budget.defer(_clock(), int.tryParse(retry ?? '') ?? 1);
      }
      if (status == 401) await _auth.invalidateSession(_identity);
      final data = jsonDecode(utf8.decode(response.bodyBytes)) as Wire;
      validateResponse(
        op,
        network,
        body,
        status,
        data,
        retryHeader: retry,
        destination: destination,
        verifiedHash: hash,
      );
      if (status >= 400) {
        throw mapGatewayError(status, data, int.tryParse(retry ?? ''));
      }
      if (status == 202) _budget.defer(_clock(), data['retryAfterSeconds']);
      if (!submit) _check(network, op);
      return _freeze(data) as Wire;
    } on StellarGatewayError {
      rethrow;
    } catch (_) {
      throw StellarGatewayError(
        'STELLAR_PROVIDER_UNAVAILABLE',
        uncertain: submit && dispatched,
      );
    }
  }

  dynamic _freeze(dynamic value) {
    if (value is List) return List.unmodifiable(value.map(_freeze));
    if (value is Wire) {
      return Map<String, dynamic>.unmodifiable(
        value.map((k, v) => MapEntry(k, _freeze(v))),
      );
    }
    return value;
  }

  Future<http.Response> _send(http.Request original) async {
    final abort = Completer<void>();
    _abort.add(abort);
    final request =
        http.AbortableRequest(
            original.method,
            original.url,
            abortTrigger: abort.future,
          )
          ..followRedirects = false
          ..headers.addAll(original.headers);
    if (original.method == 'POST') request.bodyBytes = original.bodyBytes;
    Future<http.Response> receive() async {
      final response = await _client.send(request);
      final buffer = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        requireWire(buffer.length + chunk.length <= 4 * 1024 * 1024);
        buffer.add(chunk);
      }
      return http.Response.bytes(
        buffer.takeBytes(),
        response.statusCode,
        headers: response.headers,
      );
    }

    try {
      return await receive().timeout(timeout);
    } finally {
      _abort.remove(abort);
      if (!abort.isCompleted) abort.complete();
    }
  }
}
