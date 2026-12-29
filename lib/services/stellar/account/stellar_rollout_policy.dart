import '../../../models/stellar/network.dart';
import '../../runtime_config_service.dart';

typedef StellarCapability = ({
  StellarNetwork network,
  bool available,
  DateTime observedAt,
});

/// Evaluate at the point of use. An old admission permits offline display,
/// never a new provisioning operation or signature.
class StellarRolloutPolicy {
  static const policyTtl = Duration(hours: 24);
  static const capabilityTtl = Duration(minutes: 5);

  static bool _fresh(DateTime now, DateTime observed, Duration limit) {
    final age = now.difference(observed);
    return !age.isNegative && age <= limit;
  }

  static bool visibleNetwork(
    RuntimePolicySnapshot policy,
    StellarNetwork network, {
    required bool nonProduction,
  }) =>
      network == StellarNetwork.pubnet ||
      (nonProduction && policy.stellarTestnetEnabled);

  static bool mayProbe(
    RuntimePolicySnapshot policy,
    StellarNetwork network, {
    required bool nonProduction,
    required DateTime now,
    required DateTime checkedAt,
  }) =>
      policy.stellarEnabled &&
      !policy.stellarEmergencyShutdown &&
      visibleNetwork(policy, network, nonProduction: nonProduction) &&
      _fresh(now, checkedAt, policyTtl);

  static bool admits(
    RuntimePolicySnapshot policy,
    StellarNetwork network, {
    required bool nonProduction,
    required DateTime now,
    required DateTime checkedAt,
    required StellarCapability? capability,
  }) =>
      mayProbe(
        policy,
        network,
        nonProduction: nonProduction,
        now: now,
        checkedAt: checkedAt,
      ) &&
      capability != null &&
      capability.network == network &&
      capability.available &&
      _fresh(now, capability.observedAt, capabilityTtl);
}
