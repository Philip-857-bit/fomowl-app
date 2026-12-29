import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/stellar/network.dart';

/// A Stellar view preference never changes the last legacy chain. The caller
/// supplies the networks admitted by the current wallet and rollout policy.
class StellarNetworkSelection {
  static const _key = 'stellar_active_network_v1';

  Future<StellarNetwork?> read({required Set<StellarNetwork> admitted}) async {
    final prefs = await SharedPreferences.getInstance();
    final network = StellarNetwork.tryParse(prefs.getString(_key));
    return admitted.contains(network) ? network : null;
  }

  Future<bool> select(
    StellarNetwork network, {
    required Set<StellarNetwork> admitted,
  }) async {
    if (!admitted.contains(network)) return false;
    return (await SharedPreferences.getInstance()).setString(
      _key,
      network.networkKey,
    );
  }

  Future<bool> clear() async =>
      (await SharedPreferences.getInstance()).remove(_key);
}
