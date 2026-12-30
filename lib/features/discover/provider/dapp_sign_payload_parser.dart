import 'dart:convert';

class ResolvedDappSignPayload {
  const ResolvedDappSignPayload({required this.payload, required this.preview});

  final String payload;
  final String preview;
}

class DappSignPayloadException implements Exception {
  const DappSignPayloadException(this.code, this.message);

  final int code;
  final String message;
}

ResolvedDappSignPayload resolveDappPersonalSignPayload(
  List<dynamic> params,
  String walletAddress,
) {
  if (params.length < 2) {
    throw const DappSignPayloadException(
      -32602,
      'personal_sign requires message and address.',
    );
  }
  final first = params[0]?.toString() ?? '';
  final second = params[1]?.toString() ?? '';
  final normalizedWallet = walletAddress.toLowerCase();
  final isFirstAddress = first.toLowerCase() == normalizedWallet;
  final isSecondAddress = second.toLowerCase() == normalizedWallet;
  if (!isFirstAddress && !isSecondAddress) {
    throw const DappSignPayloadException(
      -32602,
      'personal_sign requires the active wallet address.',
    );
  }
  final payload = isFirstAddress ? second : first;
  final displayPayload = dappPersonalSignPreview(payload);
  final preview = displayPayload.length > 240
      ? '${displayPayload.substring(0, 240)}...'
      : displayPayload;
  return ResolvedDappSignPayload(payload: payload, preview: preview);
}

String dappPersonalSignPreview(String payload) {
  final normalized = payload.startsWith('0x') || payload.startsWith('0X')
      ? payload.substring(2)
      : null;
  if (normalized == null ||
      normalized.length.isOdd ||
      !RegExp(r'^[0-9a-fA-F]*$').hasMatch(normalized)) {
    return payload;
  }
  try {
    final bytes = <int>[
      for (var index = 0; index < normalized.length; index += 2)
        int.parse(normalized.substring(index, index + 2), radix: 16),
    ];
    final decoded = utf8.decode(bytes);
    return decoded.trim().isEmpty ? payload : decoded;
  } on FormatException {
    return payload;
  }
}

String normalizeDappTypedDataPayload(Object? value) {
  final jsonData = switch (value) {
    String stringValue => stringValue.trim(),
    Map<dynamic, dynamic> mapValue => jsonEncode(mapValue),
    List<dynamic> listValue => jsonEncode(listValue),
    null => '',
    _ => value.toString().trim(),
  };
  if (jsonData.isEmpty) return '';
  try {
    final decoded = jsonDecode(jsonData);
    if (decoded is Map<String, dynamic> || decoded is List<dynamic>) {
      return jsonData;
    }
  } catch (_) {}
  throw const DappSignPayloadException(
    -32602,
    'Invalid typed-data signing request.',
  );
}

String summarizeDappTypedData(String jsonData) {
  try {
    final decoded = jsonDecode(jsonData);
    if (decoded is! Map<String, dynamic>) {
      return 'Review the requested typed data carefully before signing.';
    }
    final domain = decoded['domain'] as Map<String, dynamic>? ?? const {};
    final primaryType = decoded['primaryType']?.toString() ?? 'Unknown';
    final name = domain['name']?.toString() ?? 'Unknown domain';
    final version = domain['version']?.toString();
    return [
      'Domain: $name${version == null ? '' : ' v$version'}',
      'Primary type: $primaryType',
    ].join('\n');
  } catch (_) {
    return 'Review the requested typed data carefully before signing.';
  }
}
