import 'dart:typed_data';
import '../../../models/stellar/network.dart';
import '../../../models/wallet_account.dart';
import '../../runtime_config_service.dart';
import '../../storage_service.dart';
import '../account/stellar_admission_service.dart';
import '../account/stellar_provisioning_service.dart';
import '../crypto/stellar_native_crypto.dart';
import '../network/endpoints/account_client.dart';
import '../network/endpoints/meta_client.dart';
import '../network/stellar_http_transport.dart';
import 'stellar_index_evidence.dart';

/// One public-network probe per seed scan. Secrets remain on the device.
class StellarDiscoveryProbe {
  static const network = StellarNetwork.pubnet;
  final StellarAdmissionService admission;
  final StellarHttpTransport _client;
  final bool Function() active;
  StellarDiscoveryProbe._(this.admission, this._client, this.active);
  bool get available => active() && admission.isAdmitted(network);
  static Future<StellarDiscoveryProbe?> start(
    StorageService storage,
    WalletAccount wallet,
    bool Function() active,
  ) async {
    if (!active() ||
        RuntimeConfigService.instance.stellarPolicy?.policy.stellarEnabled !=
            true) {
      return null;
    }
    final policy = StellarAdmissionService(
      RuntimeConfigService.instance,
      wallet,
      storage.stellarAccounts.publicStore,
    );
    StellarHttpTransport? client;
    var admitted = false;
    try {
      if (!policy.mayProbe(network)) return null;
      client = StellarHttpTransport(
        wallet.address,
        allowed: (n, op) =>
            active() &&
            n == network &&
            ((op == 'getCapabilities' && policy.mayProbe(n)) ||
                (op == 'postActivity' && policy.isAdmitted(n))),
      );
      admitted = await policy.checkAvailability(network, client.capabilities);
      return admitted ? StellarDiscoveryProbe._(policy, client, active) : null;
    } catch (_) {
      return null;
    } finally {
      if (!admitted) {
        client?.dispose();
        policy.dispose();
      }
    }
  }

  Future<IndexActivity> check(Uint8List seed, int index) async {
    try {
      if (!available) return unavailableActivity;
      final address = await const StellarNativeCrypto().derive(seed, index);
      if (!available) return unavailableActivity;
      final wire = await _client.activity(network, [address]);
      if (!available) return unavailableActivity;
      return parse(wire['results'], address);
    } catch (_) {
      return unavailableActivity;
    }
  }

  static IndexActivity parse(Object? results, String address) {
    if (results is! List || results.length != 1 || results.first is! Map) {
      return unavailableActivity;
    }
    final row = results.first as Map;
    if (row['accountId'] != address) return unavailableActivity;
    return (
      existence: switch (row['existence']) {
        'found' => Existence.found,
        'not_found' => Existence.absent,
        _ => Existence.unavailable,
      },
      history: switch (row['history']) {
        'activity_found' => Activity.found,
        'no_activity_proven' => Activity.absent,
        'no_activity_in_coverage' => Activity.limited,
        _ => Activity.unavailable,
      },
    );
  }

  Future<void> provision(StorageService storage, WalletAccount wallet) async {
    if (available) {
      await StellarProvisioningService(
        storage,
      ).ensureWallet(wallet, network, admitted: () => available);
    }
  }

  void dispose() {
    _client.dispose();
    admission.dispose();
  }
}
