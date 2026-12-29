import '../../../../models/stellar/network.dart';
import '../../../../models/stellar/values.dart';
import '../stellar_error_mapper.dart';
import 'contract.g.dart';
import 'schema.dart';

void requireWire(bool ok) {
  if (!ok) throw const FormatException('Invalid Stellar gateway data');
}

void validateRequest(String op, Wire request) {
  final rule = stellarRoutes[op]?['request'];
  requireWire(
    stellarRoutes.containsKey(op) &&
        (rule == null ? request.isEmpty : matchesSchema(rule, request)),
  );
}

void validateResponse(
  String op,
  StellarNetwork network,
  Wire request,
  int status,
  Wire body, {
  String? retryHeader,
  StellarDestination? destination,
  String? verifiedHash,
}) {
  requireWire(matchesSchema(stellarRoutes[op]?['$status'], body));
  final seconds = retryHeader == null ? null : int.tryParse(retryHeader);
  if (retryHeader != null) requireWire(seconds != null && seconds >= 0);
  if (status >= 400) {
    final hint = retryHint(body);
    if (status == 429 || hint != null) {
      requireWire(seconds == hint && seconds != null);
    }
    if (status == 429) requireWire(seconds! > 0);
    if (body['code'] == 'FEATURE_DISABLED') requireWire(retryHeader == null);
    return;
  }
  if (body.containsKey('networkKey')) {
    requireWire(body['networkKey'] == network.networkKey);
  }
  final observed = body['observedLedger'];
  void coverage(dynamic data) {
    final c = data['coverage'];
    if (c == null) return;
    requireWire(c['fromLedger'] <= c['toLedger']);
    if (observed != null) requireWire(c['toLedger'] <= observed['sequence']);
  }

  if (op != 'getCapabilities') coverage(body);
  switch (op) {
    case 'getFees':
      var min = BigInt.zero;
      for (final field in [
        'baseFeeStroops',
        'economyPerOpStroops',
        'normalPerOpStroops',
        'priorityPerOpStroops',
      ]) {
        final value = StellarNumbers.stroops(body[field]);
        requireWire(value >= min);
        min = value;
      }
    case 'postAccount':
      if (body['result'] == 'found') {
        requireWire(body['account']['accountId'] == request['accountId']);
      }
    case 'postDestination':
      final muxed = (request['destination'] as String).startsWith('M');
      requireWire(muxed == body.containsKey('muxedId'));
      if (muxed) {
        requireWire(
          destination != null &&
              destination.address == request['destination'] &&
              destination.baseAccount == body['baseAccount'] &&
              destination.muxedId == body['muxedId'],
        );
      } else {
        requireWire(request['destination'] == body['baseAccount']);
      }
      requireWire(
        request.containsKey('asset') == body.containsKey('trustline'),
      );
    case 'postActivity':
      final remaining = (request['accountIds'] as List).toSet();
      for (final result in body['results']) {
        requireWire(remaining.remove(result['accountId']));
        coverage(result);
      }
      requireWire(remaining.isEmpty);
    case 'postSubmit':
      requireWire(
        verifiedHash != null &&
            verifiedHash == request['expectedTransactionHash'] &&
            verifiedHash == body['transactionHash'],
      );
    case 'postTransaction':
      requireWire(request['transactionHash'] == body['transactionHash']);
      if (body['ledger'] != null) {
        requireWire(body['ledger'] <= observed['sequence']);
      }
      if (body['closeTime'] != null) {
        requireWire(
          !DateTime.parse(
            body['closeTime'],
          ).isAfter(DateTime.parse(observed['closeTime'])),
        );
      }
    case 'postSequenceLookup':
      if (body['result'] == 'found') {
        final tx = body['transaction'];
        requireWire(
          tx['sourceAccount'] == request['accountId'] &&
              tx['sourceAccountSequence'] == request['sequence'],
        );
      } else {
        final min = body['scannedMinSequence'];
        final target = StellarNumbers.stroops(request['sequence']);
        requireWire(
          body['scanStop'] == 'passed_target'
              ? min != null && StellarNumbers.stroops(min) < target
              : min == null || StellarNumbers.stroops(min) > target,
        );
      }
  }
}
