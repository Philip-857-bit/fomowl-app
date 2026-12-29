import 'codecs/schema.dart';

class StellarGatewayError implements Exception {
  final String code;
  final int? status;
  final int? retryAfterSeconds;

  /// A transport failure after dispatch cannot establish transaction failure.
  final bool uncertain;
  const StellarGatewayError(
    this.code, {
    this.status,
    this.retryAfterSeconds,
    this.uncertain = false,
  });
  @override
  String toString() => 'StellarGatewayError($code)';
}

int? retryHint(Wire body) {
  if (body['error'] is Map) return body['error']['retryAfterSeconds'] as int?;
  if (body['code'] == 'MAINTENANCE_MODE') {
    return body['retryAfterSeconds'] as int;
  }
  final match = RegExp(
    r'retry in (\d+)',
  ).firstMatch(body['message']?.toString() ?? '');
  return match == null ? null : int.tryParse(match[1]!);
}

/// Only called after validating the status-specific response schema.
StellarGatewayError mapGatewayError(int status, Wire body, int? retry) {
  final code = body['error'] is Map
      ? body['error']['code'] as String
      : body['code'] as String? ?? 'STELLAR_RATE_LIMITED';
  return StellarGatewayError(
    code,
    status: status,
    retryAfterSeconds: retry == 0 ? 1 : retry,
    uncertain: status == 502 || status == 504,
  );
}
