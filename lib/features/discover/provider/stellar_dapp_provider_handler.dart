import 'package:flutter/material.dart';

import '../../../models/stellar/network.dart';
import '../../../services/stellar/transfers/stellar_xdr_signing_service.dart';
import '../../../services/wallet_service.dart';
import '../../../services/walletconnect/wallet_connect_policy.dart';
import '../permissions/dapp_permission_service.dart';
import 'dapp_stellar_provider.dart';
import 'discover_provider_approval_request.dart';

/// Bridges Discover in-app browser Freighter/Stellar RPC calls to
/// [DappStellarProvider] and `owllet-core`'s inspect-confirm-sign flow.
Future<Object?> handleDappStellarMethod({
  required BuildContext context,
  required String method,
  required String origin,
  required List<dynamic> params,
  required WalletService walletService,
  required DappPermissionService permissionService,
  required DiscoverProviderApprovalHandler? approvalHandler,
}) {
  return DappStellarProvider.handleMethod(
    method: method,
    origin: origin,
    params: params,
    walletService: walletService,
    permissionService: permissionService,
    xdrSigner:
        ({
          required String xdr,
          required String chainId,
          required String address,
          required bool submit,
        }) async {
          final network = chainId == WalletConnectPolicy.stellarTestnetChain
              ? StellarNetwork.testnet
              : chainId == WalletConnectPolicy.stellarPubnetChain
              ? StellarNetwork.pubnet
              : throw const WalletConnectPolicyException(
                  4200,
                  'Unsupported Stellar network.',
                );
          final evmWallet = await walletService.getCurrentWalletAddress();
          if (evmWallet == null || evmWallet.isEmpty) {
            throw const WalletConnectPolicyException(
              4100,
              'No active wallet found.',
            );
          }
          if (!context.mounted) {
            throw const WalletConnectPolicyException(
              4100,
              'Browser view is no longer active.',
            );
          }
          final netLabel = network == StellarNetwork.testnet
              ? 'Stellar Testnet'
              : 'Stellar Mainnet';
          try {
            return await const StellarXdrSigningService()
                .inspectSignAndMaybeSubmit(
                  evmWallet: evmWallet,
                  network: network,
                  sourceAddress: address,
                  envelopeBase64: xdr,
                  mode: StellarEnvelopeMode.general,
                  submit: submit,
                  submitProvider: 'horizon',
                  authContext: context,
                  title: 'Sign Transaction ($netLabel)',
                  confirm: (_, formattedReview) async {
                    if (!context.mounted) return false;
                    final approved = await approvalHandler?.call(
                      context,
                      DiscoverProviderApprovalRequest(
                        title: 'Sign Stellar Transaction ($netLabel)',
                        message: formattedReview,
                        confirmLabel: 'Sign',
                      ),
                    );
                    return approved ?? false;
                  },
                );
          } catch (_) {
            throw const WalletConnectPolicyException(
              4001,
              'Stellar transaction was rejected or could not be signed.',
            );
          }
        },
    promptApproval: (site) async {
      final approved = await approvalHandler?.call(
        context,
        DiscoverProviderApprovalRequest(
          title: 'Connect Stellar Account',
          message: 'Allow $site to view your public Stellar address?',
          confirmLabel: 'Connect',
        ),
      );
      return approved ?? false;
    },
  );
}
