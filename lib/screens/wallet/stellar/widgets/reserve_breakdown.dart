import 'package:flutter/material.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../services/stellar/account/stellar_reserves.dart';
import 'stellar_ltr_text.dart';

class ReserveBreakdown extends StatelessWidget {
  final StellarReserves? reserves;
  final BigInt? fee;
  const ReserveBreakdown({super.key, required this.reserves, this.fee});
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final item in [
          (l.balance, reserves?.total),
          (l.stellarReserve, reserves?.minimum),
          (l.stellarSpendable, reserves?.spendable),
          if (fee != null) (l.stellarFee, fee),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              children: [
                Text(item.$1),
                if (item.$2 == null)
                  Text(l.transactionUnavailable)
                else
                  StellarLtrText(
                    stellarAmount(item.$2, l.transactionUnavailable),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
