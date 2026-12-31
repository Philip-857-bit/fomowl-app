import 'package:flutter/material.dart';
import '../../../../models/wallet_account.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../services/wallet_service.dart';
import '../widgets/block_reason_banner.dart';

class StellarDiscoveryNotice extends StatelessWidget {
  final List<WalletAccount> accounts;
  const StellarDiscoveryNotice(this.accounts, {super.key});
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return ValueListenableBuilder(
      valueListenable: WalletService.discoveryStatus,
      builder: (context, status, child) =>
          FutureBuilder<({bool retry, bool limited})>(
            future: WalletService().stellarSafety.coverage(accounts),
            builder: (context, snapshot) {
              final data = snapshot.data;
              if (data == null) return const SizedBox.shrink();
              final showRetry =
                  status != SeedDiscoveryStatus.idle && data.retry;
              return Column(
                children: [
                  if (showRetry) BlockReasonBanner(l.stellarRetryScan),
                  if (data.limited) BlockReasonBanner(l.stellarLimitedScan),
                ],
              );
            },
          ),
    );
  }
}
