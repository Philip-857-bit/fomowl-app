import 'package:flutter/material.dart';
import '../../../../models/stellar/transaction.dart';
import '../widgets/memo_display.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/stellar/account.dart';
import '../../../../models/stellar/values.dart';
import '../../../../services/stellar/transfers/stellar_intent_service.dart';
import '../widgets/address_chunks.dart';
import '../widgets/block_reason_banner.dart';
import '../widgets/network_badge.dart';
import '../widgets/stellar_ltr_text.dart';

Future<bool> confirmStellarReview(
  BuildContext context,
  StellarReview review,
  LedgerParameters ledger, {
  required bool changed,
}) async {
  final l = AppLocalizations.of(context);
  final i = review.intent;
  final asset = i.summary.asset;
  final setup = i.summary.operation == StellarOperation.changeTrust;
  final create = i.summary.operation == StellarOperation.createAccount;
  final memo = i.summary.memo;
  final label = setup ? l.stellarEnable : l.confirmTransfer;
  if (review.duplicate) {
    final acknowledged = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(l.actionRequired),
        content: Text(l.stellarDuplicate),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l.continue_),
          ),
        ],
      ),
    );
    if (acknowledged != true || !context.mounted) return false;
  }
  var accepted = false;
  return await showDialog<bool>(
        context: context,
        builder: (dialog) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            scrollable: true,
            title: Text(label),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                NetworkBadge(i.network),
                if (changed) BlockReasonBanner(l.stellarChanged),
                if (review.duplicate) BlockReasonBanner(l.stellarDuplicate),
                if (!setup) ...[
                  if (create) BlockReasonBanner(l.stellarActivation),
                  Text(l.stellarAddress),
                  AddressChunks(i.summary.destination!.address),
                  if (memo.type == StellarMemoType.none)
                    Text(l.stellarWithout)
                  else ...[
                    Text(memo.type.name),
                    MemoDisplay(memo.value),
                  ],
                ],
                if (asset is IssuedAsset) ...[
                  Text(l.stellarIssuer),
                  AddressChunks(asset.issuer),
                ],
                for (final item in [
                  (
                    setup ? l.stellarLimit : l.amount,
                    i.summary.amountOrLimit,
                    asset is IssuedAsset ? asset.code : 'XLM',
                  ),
                  if (setup)
                    (l.stellarReserve, ledger.baseReserveStroops, 'XLM'),
                  if (create)
                    (
                      l.stellarMinimum,
                      ledger.baseReserveStroops * BigInt.two,
                      'XLM',
                    ),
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
                child: Text(label),
              ),
            ],
          ),
        ),
      ) ??
      false;
}
