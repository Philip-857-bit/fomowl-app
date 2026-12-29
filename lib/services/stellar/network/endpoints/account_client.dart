import '../../../../models/stellar/account.dart';
import '../../../../models/stellar/network.dart';
import '../../../../models/stellar/values.dart';
import '../codecs/account_codec.dart';
import '../codecs/schema.dart';
import '../stellar_http_transport.dart';
import '../stellar_error_mapper.dart';

extension StellarAccountClient on StellarHttpTransport {
  Future<StellarAccountState> account(
    StellarNetwork n,
    String accountId,
  ) async {
    try {
      return decodeAccount(
        n,
        accountId,
        await call(n, 'postAccount', fields: {'accountId': accountId}),
      );
    } on StellarGatewayError catch (e) {
      if (e.code != 'STELLAR_PROVIDER_UNAVAILABLE') rethrow;
      return AccountUnavailable(n, accountId);
    }
  }

  Future<SequenceObservation> accountSequence(
    StellarNetwork n,
    String accountId,
  ) async {
    final data = await call(
      n,
      'postAccountSequence',
      fields: {'accountId': accountId},
    );
    final o = data['observation'];
    return (
      network: n,
      accountId: accountId,
      sequence: o['sequence'] == null
          ? null
          : StellarNumbers.stroops(o['sequence']),
      observedLedger: (
        sequence: o['ledger'] as int,
        closeTime: DateTime.parse(o['closeTime']).toUtc(),
      ),
    );
  }

  Future<Wire> destination(
    StellarNetwork n,
    StellarDestination address, {
    IssuedAsset? asset,
  }) => call(
    n,
    'postDestination',
    destination: address,
    fields: {
      'destination': address.address,
      if (asset != null) 'asset': {'code': asset.code, 'issuer': asset.issuer},
    },
  );
  Future<Wire> activity(StellarNetwork n, List<String> accounts) => call(
    n,
    'postActivity',
    fields: {'accountIds': List<String>.unmodifiable(accounts)},
  );
  Future<Wire> history(
    StellarNetwork n,
    String accountId, {
    String? cursor,
    DateTime? since,
    int limit = 50,
  }) => call(
    n,
    'postHistory',
    fields: {
      'accountId': accountId,
      'limit': limit,
      'cursor': ?cursor,
      if (since != null) 'since': since.toUtc().toIso8601String(),
    },
  );
}
