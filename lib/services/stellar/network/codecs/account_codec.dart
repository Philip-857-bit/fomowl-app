import '../../../../models/stellar/account.dart';
import '../../../../models/stellar/network.dart';
import '../../../../models/stellar/values.dart';
import 'schema.dart';

ObservedLedger observed(Wire value) => (
  sequence: value['sequence'] as int,
  closeTime: DateTime.parse(value['closeTime']).toUtc(),
);

StellarBalance balance(Wire row) {
  final asset = row['asset'];
  final flags = row['issuerFlags'];
  final native = asset == 'native';
  return (
    asset: native
        ? StellarAsset.native
        : IssuedAsset(asset['code'], asset['issuer']),
    balance: StellarNumbers.stroops(row['balanceStroops']),
    buyingLiabilities: StellarNumbers.stroops(row['buyingLiabilitiesStroops']),
    sellingLiabilities: StellarNumbers.stroops(
      row['sellingLiabilitiesStroops'],
    ),
    trustline: native
        ? null
        : (
            limit: StellarNumbers.stroops(row['limitStroops']),
            authorization: switch (row['authorization']) {
              'authorized' => TrustlineAuthorization.authorized,
              'authorized_to_maintain_liabilities' =>
                TrustlineAuthorization.maintainLiabilities,
              _ => TrustlineAuthorization.unauthorized,
            },
            authRequired: flags['authRequired'] as bool,
            authRevocable: flags['authRevocable'] as bool,
            clawbackEnabled: flags['clawbackEnabled'] as bool,
          ),
  );
}

StellarAccountState decodeAccount(
  StellarNetwork network,
  String id,
  Wire data,
) {
  final ledger = observed(data['observedLedger']);
  if (data['result'] == 'not_found') return AccountAbsent(network, id, ledger);
  final a = data['account'] as Wire;
  final t = a['thresholds'];
  return ActiveStellarAccount(
    network,
    id,
    observedLedger: ledger,
    sequence: StellarNumbers.stroops(a['sequence']),
    subentryCount: a['numSubentries'],
    numSponsoring: a['numSponsoring'],
    numSponsored: a['numSponsored'],
    balances: (a['balances'] as List).cast<Wire>().map(balance),
    signers: (a['signers'] as List).cast<Wire>().map(
      (s) => (
        key: s['key'] as String,
        weight: s['weight'] as int,
        type: s['type'] as String? ?? 'unknown',
      ),
    ),
    thresholds: (
      masterWeight: t['masterWeight'] as int,
      low: t['low'] as int,
      medium: t['medium'] as int,
      high: t['high'] as int,
    ),
  );
}
