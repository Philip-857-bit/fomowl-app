import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/services/stellar/network/codecs/contract_codec.dart';
import 'package:fomowl_wallet/services/stellar/network/codecs/schema.dart';

List<Wire> fixtures() => [
  for (final file in Directory(
    'test/fixtures/stellar/acceptance/contract',
  ).listSync().whereType<File>().where((f) => f.path.endsWith('.json')))
    ...(jsonDecode(file.readAsStringSync())['cases'] as List).cast<Wire>(),
];

void main() {
  test('all frozen v1 conformance cases on all twelve operations', () {
    final rows = fixtures();
    expect(rows.length, 152);
    expect(rows.map((r) => r['operationId']).toSet(), hasLength(12));
    final canonical = rows.firstWhere(
      (r) =>
          r['operationId'] == 'postSubmit' &&
          r['status'] == 200 &&
          r['expect'] == 'conforms',
    );
    final muxed = rows.firstWhere((r) => r['id'] == 'destination_m_address');
    final destination = StellarDestination.muxed(
      muxed['request']['destination'],
      muxed['body']['baseAccount'],
      muxed['body']['muxedId'],
    );
    final failures = <String>[];
    for (final row in rows) {
      final op = row['operationId'] as String;
      final request = row['request'] as Wire? ?? <String, dynamic>{};
      final parsed = StellarNetwork.tryParse(row['networkKey']);
      if (parsed == null) expect(row['status'], 404);
      // Error bodies do not carry a network key.
      final network = parsed ?? StellarNetwork.testnet;
      var valid = true;
      try {
        validateRequest(op, request);
        if (row['target'] != 'request') {
          validateResponse(
            op,
            network,
            request,
            row['status'],
            row['body'],
            destination: destination,
            verifiedHash:
                network.networkKey == canonical['networkKey'] &&
                    request['envelopeXdr'] ==
                        canonical['request']['envelopeXdr']
                ? canonical['request']['expectedTransactionHash']
                : null,
            retryHeader: row['headers']?['Retry-After']?.toString(),
          );
        }
      } on FormatException {
        valid = false;
      }
      if (valid != (row['expect'] == 'conforms')) failures.add(row['id']);
    }
    expect(failures, isEmpty);
  });
}
