import 'package:flutter/foundation.dart';
import '../../../config/app_environment.dart';
import '../transfers/stellar_fee_policy.dart';
import '../network/codecs/account_codec.dart';
import '../../../models/stellar/account.dart';
import '../../../models/stellar/network.dart';
import '../../../models/stellar/values.dart';
import '../../bitcoin/bitcoin_rollout_service.dart';
import '../../runtime_config_service.dart';
import '../../storage_service.dart';
import '../assets/stellar_asset_verification.dart';
import '../crypto/stellar_native_crypto.dart';
import '../network/stellar_http_transport.dart';
import '../network/endpoints/account_client.dart';
import '../network/endpoints/meta_client.dart';
import 'stellar_rollout_policy.dart';

typedef ReceiveTarget = ({
  String wallet,
  StellarNetwork network,
  String address,
  Object generation,
});
typedef DepositEvidence = ({
  StellarAccountState account,
  LedgerParameters? ledger,
  StellarAssetVerification assets,
  StellarFeeStats? stats,
});

/// Public admission data only. No vault access or gateway probe on screen open.
class StellarReceiveService {
  final _accounts = StorageService().stellarAccounts;
  final runtime = RuntimeConfigService.instance;
  StellarHttpTransport? _client;
  bool _disposed = false;
  bool _visible(StellarNetwork network) {
    final policy = runtime.stellarPolicy?.policy;
    return !_disposed &&
        (policy == null
            ? network == StellarNetwork.pubnet
            : policy.stellarEnabled &&
                  !policy.stellarEmergencyShutdown &&
                  StellarRolloutPolicy.visibleNetwork(
                    policy,
                    network,
                    nonProduction:
                        AppEnvironment.isStagingBackend ||
                        BitcoinRolloutPolicy.buildAudience !=
                            BitcoinBuildAudience.production,
                  ));
  }

  bool current(ReceiveTarget target, String wallet) =>
      wallet.isNotEmpty &&
      target.wallet == wallet.toLowerCase() &&
      _visible(target.network) &&
      identical(target.generation, _accounts.capture(wallet));

  Future<List<ReceiveTarget>> choices(String wallet) async {
    final id = wallet.toLowerCase();
    if (!RegExp(r'^0x[a-f0-9]{40}$').hasMatch(id)) return [];
    final token = _accounts.capture(id);
    final choices = <ReceiveTarget>[];
    for (final n in StellarNetwork.values) {
      if (!_visible(n)) continue;
      try {
        final record = await _accounts.publicStore.read(id, n);
        if (record == null) continue;
        final address = record.gAddress;
        final decoded = await const StellarNativeCrypto().decode(address);
        if (decoded.muxedId != null || decoded.baseAccount != address) continue;
        final target = (
          wallet: id,
          network: n,
          address: address,
          generation: token,
        );
        if (current(target, id)) choices.add(target);
      } catch (_) {
        continue;
      }
    }
    return choices;
  }

  Future<DepositEvidence?> check(ReceiveTarget target) async {
    final n = target.network;
    final start = runtime.stellarPolicy;
    bool live() =>
        start != null &&
        current(target, target.wallet) &&
        start == runtime.stellarPolicy &&
        StellarRolloutPolicy.mayProbe(
          start.policy,
          n,
          nonProduction:
              AppEnvironment.isStagingBackend ||
              BitcoinRolloutPolicy.buildAudience !=
                  BitcoinBuildAudience.production,
          now: DateTime.now(),
          checkedAt: start.checkedAt,
        );
    if (!live()) return null;
    _client?.dispose();
    final client = _client = StellarHttpTransport(
      target.wallet,
      allowed: (network, op) => network == n && live(),
    );
    try {
      final cap = await client.capabilities(n);
      if (!cap.available || !live()) return null;
      final account = await client.account(n, target.address);
      LedgerParameters? ledger;
      try {
        ledger = await client.ledger(n);
      } catch (_) {
        ledger = null;
      }
      final approved = <IssuedAsset>[];
      if (account is ActiveStellarAccount) {
        try {
          final wire = await client.assets(n);
          for (final asset in wire['assets'] as List) {
            if (asset['kind'] == 'credit_alphanum4' &&
                asset['code'] == 'USDC') {
              approved.add(IssuedAsset('USDC', asset['issuer'] as String));
            }
          }
        } catch (_) {
          approved.clear();
        }
      }
      StellarFeeStats? stats;
      if (account is ActiveStellarAccount && ledger != null && live()) {
        try {
          final wire = await client.fees(n);
          stats = (
            network: n,
            observedLedger: observed(wire['observedLedger']),
            baseFee: StellarNumbers.stroops(wire['baseFeeStroops']),
            recommended: StellarNumbers.stroops(wire['normalPerOpStroops']),
            stale: wire['stale'] as bool,
          );
        } catch (_) {
          stats = null;
        }
      }
      if (!live()) return null;
      return (
        stats: stats,
        account: account,
        ledger: ledger,
        assets: StellarAssetVerification(
          n,
          approved,
          report: (reason) => debugPrint('Stellar asset verification: $reason'),
        ),
      );
    } catch (_) {
      return null;
    } finally {
      client.dispose();
      if (identical(client, _client)) _client = null;
    }
  }

  void dispose() {
    _disposed = true;
    _client?.dispose();
  }
}
