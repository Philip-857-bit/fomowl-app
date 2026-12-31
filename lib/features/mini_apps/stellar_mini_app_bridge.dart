import 'package:flutter/material.dart';

import '../../models/stellar/network.dart';
import '../../models/stellar/values.dart';
import '../../screens/wallet/stellar/review/stellar_confirmation.dart';
import '../../services/stellar/account/stellar_admission_service.dart';
import '../../services/stellar/account/stellar_home_balance_service.dart';
import '../../services/stellar/account/stellar_receive_service.dart';
import '../../services/stellar/transfers/stellar_payment_input.dart';
import '../../services/stellar/transfers/stellar_swap_service.dart';
import '../../services/stellar/transfers/stellar_testnet_session.dart';
import '../../services/storage_service.dart';

/// Stellar bridge adapter for [MiniAppHostScreen] (OwlletPay consumer
/// withdrawals & Merchant Pay widget reads).
///
/// Only public `G...` addresses and balance evidence leave this boundary.
/// Transfers reuse `paymentInput`, `StellarTransferSession`, and
/// `confirmStellarReview` so the Rust vault custody rules stay intact.
class StellarMiniAppBridge {
  const StellarMiniAppBridge._();

  static Future<String?> resolvePublicAddress(
    String? evmWallet, {
    StellarNetwork network = StellarNetwork.pubnet,
  }) async {
    final normalized = evmWallet?.trim().toLowerCase() ?? '';
    if (normalized.isEmpty) return null;
    try {
      final store = StorageService().stellarAccounts.publicStore;
      final primary = await store.read(normalized, network);
      return primary?.gAddress;
    } catch (_) {
      return null;
    }
  }

  static Future<List<Map<String, dynamic>>> fetchNetworkBalances(
    String evmWallet,
  ) async {
    final normalized = evmWallet.trim();
    if (normalized.isEmpty) return const [];
    final service = StellarHomeBalanceService();
    try {
      final snapshot = await service.load(normalized);
      if (snapshot == null) return const [];
      final xlmStroops = snapshot.xlmBalanceStroops ?? BigInt.zero;
      final balances = <Map<String, dynamic>>[
        <String, dynamic>{
          'symbol': 'XLM',
          'name': 'Stellar',
          'networkKey': 'stellar:mainnet',
          'chainFamily': 'stellar',
          'decimals': 7,
          'balance': xlmStroops.toDouble() / 1e7,
          'balanceRaw': xlmStroops.toString(),
          'priceUsd': snapshot.xlmPriceUsd ?? 0.0,
          'valueUsd': snapshot.xlmValueUsd ?? 0.0,
          'contractAddress': null,
          'isNative': true,
        },
      ];
      for (final held in snapshot.issuedAssets) {
        balances.add(<String, dynamic>{
          'symbol': held.asset.code,
          'name': held.displayName,
          'networkKey': 'stellar:mainnet',
          'chainFamily': 'stellar',
          'decimals': 7,
          'balance': held.balanceStroops.toDouble() / 1e7,
          'balanceRaw': held.balanceStroops.toString(),
          'priceUsd': held.priceUsd ?? 0.0,
          'valueUsd': held.valueUsd ?? 0.0,
          'contractAddress': '${held.asset.code}:${held.asset.issuer}',
          'isNative': false,
        });
      }
      return balances;
    } catch (_) {
      return const [];
    } finally {
      service.dispose();
    }
  }

  static Future<Map<String, dynamic>> executeTransfer({
    required BuildContext context,
    required String evmWallet,
    required Map<String, dynamic> request,
  }) async {
    final toAddress = request['toAddress']?.toString().trim() ?? '';
    final amountBaseUnits = BigInt.tryParse(
      request['amountBaseUnits']?.toString() ?? '',
    );
    final rawContract = request['tokenContract']?.toString().trim();
    final memo = request['memo']?.toString().trim() ?? '';
    final rawNetwork = request['networkKey']?.toString().trim() ?? '';
    final networkKey = rawNetwork == 'stellar:mainnet'
        ? 'stellar:pubnet'
        : rawNetwork;
    final memoRequired = request['memoRequired'] == true;

    if (toAddress.isEmpty ||
        amountBaseUnits == null ||
        amountBaseUnits <= BigInt.zero) {
      return const <String, dynamic>{
        'ok': false,
        'error': 'Invalid Stellar transfer request.',
      };
    }
    if (memoRequired && memo.isEmpty) {
      return const <String, dynamic>{
        'ok': false,
        'error': 'Required Stellar deposit memo is missing.',
      };
    }

    final StellarNetwork preferredNetwork;
    if (networkKey == 'stellar:testnet') {
      preferredNetwork = StellarNetwork.testnet;
    } else if (networkKey.isEmpty || networkKey == 'stellar:pubnet') {
      preferredNetwork = StellarNetwork.pubnet;
    } else {
      return const <String, dynamic>{
        'ok': false,
        'error': 'Unsupported Stellar network.',
      };
    }
    if (!StellarAdmissionService.canSignExternal(preferredNetwork)) {
      return const <String, dynamic>{
        'ok': false,
        'error': 'Stellar transfers are currently disabled.',
      };
    }
    final receiveService = StellarReceiveService();
    try {
      final choices = await receiveService.choices(evmWallet);
      final target = choices
          .where((c) => c.network == preferredNetwork)
          .firstOrNull;
      if (target == null) {
        return const <String, dynamic>{
          'ok': false,
          'error': 'No Stellar account is provisioned for this network.',
        };
      }
      final asset = parseStellarIssuedId(rawContract);
      final summary = await paymentInput(
        network: target.network,
        address: toAddress,
        usdc: false,
        asset: asset,
        amount: formatStroopsDecimal(amountBaseUnits.toString()),
        kind: memo.isEmpty ? StellarMemoType.none : StellarMemoType.text,
        memo: memo,
      );
      if (!context.mounted) {
        return const <String, dynamic>{
          'ok': false,
          'error': 'Mini-app closed before Stellar confirmation.',
        };
      }
      final session = StellarTransferSession(
        target,
        () => context.mounted && receiveService.current(target, evmWallet),
      );
      try {
        final identity = await session.send(
          context,
          summary,
          false,
          (review, ledger) =>
              confirmStellarReview(context, review, ledger, changed: false),
        );
        if (identity == null) {
          return const <String, dynamic>{
            'ok': false,
            'error': 'Stellar transfer was cancelled.',
          };
        }
        return <String, dynamic>{
          'ok': true,
          'txHash': identity.transactionHash,
          'transactionHash': identity.transactionHash,
        };
      } finally {
        session.dispose();
      }
    } on FormatException {
      return const <String, dynamic>{
        'ok': false,
        'error': 'Invalid Stellar destination, asset, amount, or memo.',
      };
    } catch (error) {
      return <String, dynamic>{'ok': false, 'error': error.toString()};
    } finally {
      receiveService.dispose();
    }
  }

  static List<Map<String, dynamic>> appendStellarNetwork(
    List<Map<String, dynamic>> networks,
    String? stellarWalletAddress,
  ) {
    if (stellarWalletAddress == null ||
        networks.any((e) => e['networkKey'] == 'stellar:mainnet')) {
      return networks;
    }
    return <Map<String, dynamic>>[
      ...networks,
      <String, dynamic>{
        'networkKey': 'stellar:mainnet',
        'name': 'Stellar',
        'symbol': 'XLM',
        'logoUrl': '/assets/chains/stellar.svg',
        'chainFamily': 'stellar',
      },
    ];
  }

  static String? activeKeyFor(StellarNetwork? network) => switch (network) {
    StellarNetwork.pubnet => 'stellar:mainnet',
    StellarNetwork.testnet => 'stellar:testnet',
    null => null,
  };

  static bool isStellarKey(String key) =>
      key == 'stellar:mainnet' ||
      key == 'stellar:pubnet' ||
      key == 'stellar:testnet';

  static Future<Map<String, dynamic>> fetchBalancesPayload(
    String walletAddress,
  ) async => <String, dynamic>{
    'ok': true,
    'complete': true,
    'balances': await fetchNetworkBalances(walletAddress),
  };

  static Future<Map<String, dynamic>> executeBridgeStep({
    required BuildContext context,
    required Future<String?> Function() resolveEvmWallet,
    required Map<String, dynamic> bridgeContext,
    required Map<String, dynamic> stepRequest,
  }) async {
    final evmWallet =
        await resolveEvmWallet() ??
        bridgeContext['walletAddress']?.toString() ??
        '';
    if (!context.mounted) {
      return const <String, dynamic>{
        'ok': false,
        'error': 'Mini-app closed before Stellar transfer.',
      };
    }
    return executeTransfer(
      context: context,
      evmWallet: evmWallet,
      request: stepRequest,
    );
  }
}
