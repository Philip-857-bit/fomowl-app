import 'package:flutter/material.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/stellar/account.dart';
import '../../../../models/stellar/values.dart';
import '../../../../services/stellar/transfers/stellar_intent_service.dart';
import '../widgets/address_chunks.dart';
import '../widgets/block_reason_banner.dart';
import '../widgets/network_badge.dart';
import '../widgets/stellar_ltr_text.dart';

Future<bool> confirmUsdc(
  BuildContext context,
  StellarReview review,
  LedgerParameters ledger, {
  required bool changed,
}) async {
  final l = AppLocalizations.of(context);
  final i = review.intent;
  final asset = i.summary.asset as IssuedAsset;
  var accepted = false;
  return await showDialog<bool>(
        context: context,
        builder: (dialog) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            scrollable: true,
            title: Text(l.stellarEnable),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                NetworkBadge(i.network),
                if (changed) BlockReasonBanner(l.stellarChanged),
                if (review.duplicate) BlockReasonBanner(l.stellarDuplicate),
                Text(l.stellarIssuer),
                AddressChunks(asset.issuer),
                for (final item in [
                  (l.stellarLimit, i.summary.amountOrLimit, asset.code),
                  (l.stellarReserve, ledger.baseReserveStroops, 'XLM'),
                  (l.stellarFee, i.confirmedMaxFee, 'XLM'),
                ]) ...[
                  const SizedBox(height: 12),
                  Text(item.$1),
                  StellarLtrText(
                    stellarAmount(
                      item.$2,
                      l.transactionUnavailable,
                      unit: item.$3,
                    ),
                  ),
                ],
                if (review.warnDelay) BlockReasonBanner(l.stellarDelay),
                if (review.highFee)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l.stellarHigh),
                    value: accepted,
                    onChanged: (v) => update(() => accepted = v == true),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: Text(l.cancel),
              ),
              FilledButton(
                onPressed: review.highFee && !accepted
                    ? null
                    : () => Navigator.pop(dialog, true),
                child: Text(l.stellarEnable),
              ),
            ],
          ),
        ),
      ) ??
      false;
}
