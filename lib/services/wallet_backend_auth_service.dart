import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/app_environment.dart';
import '../models/wallet_account.dart';
import '../utils/app_error_utils.dart';
import 'storage_service.dart';
import 'wallet_service.dart';
import 'http_client_service.dart';

class WalletBackendAuthService {
  static final Map<String, Future<String>> _defaultInflightSessionRequests =
      <String, Future<String>>{};

  WalletBackendAuthService({
    StorageService? storageService,
    WalletService? walletService,
    HttpClientService? httpClientService,
  }) : _productionAffiliate = false,
       _inflightSessionRequests = _defaultInflightSessionRequests,
       _storageService = storageService ?? StorageService(),
       _walletService = walletService ?? WalletService(),
       _httpClientService = httpClientService ?? HttpClientService();

  WalletBackendAuthService.productionAffiliate({
    WalletService? walletService,
    HttpClientService? httpClientService,
  }) : _productionAffiliate = true,
       _inflightSessionRequests = <String, Future<String>>{},
       _storageService = null,
       _walletService = walletService ?? WalletService(),
       _httpClientService = httpClientService ?? HttpClientService();

  final bool _productionAffiliate;
  final Map<String, Future<String>> _inflightSessionRequests;
  final StorageService? _storageService;
  final WalletService _walletService;
  final HttpClientService _httpClientService;
  final _productionSessions = <String, Map<String, String>>{};

  static String _canonicalWalletIdentity(String walletAddress) {
    final trimmed = walletAddress.trim();
    if (WalletAccount.isStellarAccountAddress(trimmed)) return trimmed;
    return trimmed.toLowerCase();
  }

  Future<String?> getValidSessionToken(String walletAddress) async {
    final normalized = _canonicalWalletIdentity(walletAddress);
    final session = _productionAffiliate
        ? _productionSessions[normalized]
        : await _storageService!.getBackendSession(normalized);
    if (session == null) return null;
    final expiresAt = DateTime.tryParse(session['expiresAt'] ?? '');
    if (expiresAt == null || !expiresAt.isAfter(DateTime.now().toUtc())) {
      await invalidateSession(normalized);
      return null;
    }
    return session['token'];
  }

  Future<String> ensureWalletSession(String walletAddress) async {
    final normalizedWalletAddress = _canonicalWalletIdentity(walletAddress);
    final cached = await getValidSessionToken(normalizedWalletAddress);
    if (cached != null) return cached;

    final inFlight = _inflightSessionRequests[normalizedWalletAddress];
    if (inFlight != null) {
      return inFlight;
    }

    final sessionFuture = _createWalletSession(normalizedWalletAddress);
    _inflightSessionRequests[normalizedWalletAddress] = sessionFuture;

    try {
      return await sessionFuture;
    } finally {
      if (identical(
        _inflightSessionRequests[normalizedWalletAddress],
        sessionFuture,
      )) {
        _inflightSessionRequests.remove(normalizedWalletAddress);
      }
    }
  }

  Future<void> invalidateSession(String walletAddress) async {
    final normalized = _canonicalWalletIdentity(walletAddress);
    if (_productionAffiliate) {
      _productionSessions.remove(normalized);
      return;
    }
    await _storageService!.clearBackendSession(normalized);
  }

  Future<http.Response> sendAuthorized(
    String walletAddress,
    Future<http.Response> Function(Map<String, String> headers) send,
    Map<String, String> headers,
  ) async {
    final initialHeaders = await _buildAuthHeaders(walletAddress, headers);
    final firstResponse = await send(initialHeaders);
    if (firstResponse.statusCode != 401) {
      return firstResponse;
    }

    await invalidateSession(walletAddress);
    final retryHeaders = await _buildAuthHeaders(walletAddress, headers);
    return send(retryHeaders);
  }

  Future<Map<String, String>> _buildAuthHeaders(
    String walletAddress,
    Map<String, String> headers,
  ) async {
    final token = await ensureWalletSession(walletAddress);
    return {...headers, 'Authorization': 'Bearer $token'};
  }

  Future<String> _createWalletSession(String walletAddress) async {
    final challengeResponse = await _httpClientService
        .sendWithRetry(
          () => _httpClientService.client.post(
            _authEndpoint('challenge'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'walletAddress': walletAddress}),
          ),
        )
        .timeout(const Duration(seconds: 8));

    if (challengeResponse.statusCode != 200) {
      throw Exception(
        _extractError(
          challengeResponse.body,
          'Unable to verify wallet ownership.',
        ),
      );
    }

    final challengeData =
        jsonDecode(challengeResponse.body) as Map<String, dynamic>;
    final challenge = challengeData['challenge']?.toString();
    final message = challengeData['message']?.toString();
    if (challenge == null ||
        challenge.isEmpty ||
        message == null ||
        message.isEmpty) {
      throw Exception('Unable to verify wallet ownership.');
    }

    final signature = await _walletService.signBackendAuthChallenge(
      walletAddress,
      message,
    );

    final verifyResponse = await _httpClientService
        .sendWithRetry(
          () => _httpClientService.client.post(
            _authEndpoint('verify'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'walletAddress': walletAddress,
              'challenge': challenge,
              'signature': signature,
            }),
          ),
        )
        .timeout(const Duration(seconds: 8));

    if (verifyResponse.statusCode != 200) {
      throw Exception(
        _extractError(
          verifyResponse.body,
          'Unable to verify wallet ownership.',
        ),
      );
    }

    final verifyData = jsonDecode(verifyResponse.body) as Map<String, dynamic>;
    final token = verifyData['token']?.toString();
    final expiresAt = verifyData['expiresAt']?.toString();
    if (token == null ||
        token.isEmpty ||
        expiresAt == null ||
        expiresAt.isEmpty) {
      throw Exception('Unable to verify wallet ownership.');
    }

    if (_productionAffiliate) {
      _productionSessions[walletAddress] = {
        'token': token,
        'expiresAt': expiresAt,
      };
    } else {
      await _storageService!.saveBackendSession(
        walletAddress: walletAddress,
        token: token,
        expiresAt: expiresAt,
      );
    }
    return token;
  }

  Uri _authEndpoint(String action) => _productionAffiliate
      ? Uri.https('core.owlletapp.com', '/api/settings/auth/$action')
      : AppEnvironment.settings('/auth/$action');

  String _extractError(String body, String fallback) {
    return AppErrorUtils.backendMessage(body, fallback: fallback);
  }
}
