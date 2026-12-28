import '../../../../models/stellar/account.dart';
import '../../../../models/stellar/network.dart';
import '../../../../models/stellar/values.dart';
import '../../account/stellar_rollout_policy.dart';
import '../codecs/account_codec.dart';
import '../codecs/schema.dart';
import '../stellar_http_transport.dart';

extension StellarMetaClient on StellarHttpTransport {
  Future<StellarCapability> capabilities(StellarNetwork n) async {
    final start = DateTime.now().toUtc();
    final data = await call(n, 'getCapabilities');
    return (
      network: n,
      available: data['available'] as bool,
      observedAt: start,
    );
  }

  Future<LedgerParameters> ledger(StellarNetwork n) async {
    final data = await call(n, 'getLedger');
    return (
      network: n,
      observedLedger: observed(data['observedLedger']),
      baseFeeStroops: StellarNumbers.stroops(data['baseFeeStroops']),
      baseReserveStroops: StellarNumbers.stroops(data['baseReserveStroops']),
    );
  }

  Future<Wire> fees(StellarNetwork n) => call(n, 'getFees');
  Future<Wire> assets(StellarNetwork n) => call(n, 'getAssets');
}
