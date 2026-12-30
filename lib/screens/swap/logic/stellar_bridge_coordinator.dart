import 'package:flutter/material.dart';

import '../../../services/bridge_service.dart';
import '../../../services/stellar/transfers/stellar_swap_service.dart';
import '../../wallet/stellar/review/stellar_confirmation.dart';
import 'stellar_swap_adapter.dart';

/// Runs a Stellar bridge deposit via [StellarSwapService] and returns an error
/// message on failure, or `null` when handled cleanly.
Future<({String? error, bool completed})> runStellarBridgeDeposit({
  required BuildContext context,
  required BridgeService bridgeService,
  required StellarSwapLaunchContext? stellarContext,
  required BridgeQuote quote,
  required String? expectedAssetId,
}) async {
  if (stellarContext == null) {
    return (
      error: 'Open Bridge from a Stellar asset to sign Stellar deposits.',
      completed: false,
    );
  }
  try {
    final txHash = await StellarSwapService(bridge: bridgeService)
        .executeStellarBridgeDeposit(
          context: context,
          target: stellarContext.target,
          quote: quote,
          expectedAssetId: expectedAssetId,
          current: stellarContext.current,
          confirm: (r, ledger) =>
              confirmStellarReview(context, r, ledger, changed: false),
        );
    return (error: null, completed: txHash != null);
  } catch (error) {
    return (
      error: 'Unable to start Stellar bridge deposit: $error',
      completed: false,
    );
  }
}
