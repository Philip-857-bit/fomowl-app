import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/stellar/journal.dart';
import '../../../../models/stellar/network.dart';
import '../../../../models/stellar/transaction.dart';
import '../../../../models/stellar/values.dart';
import '../../../../services/stellar/history/stellar_history_merge.dart';
import '../../../transaction/widgets/history_detail_components.dart';
import '../widgets/stellar_ltr_text.dart';
import '../widgets/memo_display.dart';

String publicReviewDetails(
  StellarNetwork network,
  String hash,
  BigInt sequence,
) {
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hash) || sequence <= BigInt.zero) {
    throw const FormatException();
  }
  final path = network == StellarNetwork.pubnet ? 'public' : 'testnet';
  return '${network.networkKey}\n$hash\n$sequence\nhttps://stellar.expert/explorer/$path/tx/$hash';
}

class StellarHistoryTile extends StatelessWidget {
  final HistoryRow row;
  final String accountId;
  final StellarNetwork network;
  final Future<void> Function() onReview;
  const StellarHistoryTile({
    super.key,
    required this.row,
    required this.accountId,
    required this.network,
    required this.onReview,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final item = row.ledgerItem;
    final id = row.local;
    final summary = id?.summary;
    final sequence = id?.sequence;
    final hash = row.key.hash;
    final review = row.pending == JournalState.needsReview;
    final status = switch (row.terminal) {
      TerminalOutcome.confirmed => l.confirmedLabel,
      TerminalOutcome.failed => l.failedLabel,
      TerminalOutcome.reviewed => l.stellarUnresolved,
      null => switch (row.pending) {
        JournalState.needsReview => l.actionRequired,
        JournalState.unresolved ||
        JournalState.unknownOutcome ||
        JournalState.sequenceConsumed => l.stellarUnresolved,
        JournalState.rejected => l.stellarCheckHistory,
        _ => l.pendingLabel,
      },
      TerminalOutcome.rejected => l.stellarRejected,
      TerminalOutcome.expired => l.stellarExpired,
      TerminalOutcome.superseded => l.stellarSuperseded,
    };
    final asset = item?.asset ?? summary?.asset;
    final amount = item != null
        ? item.amountStroops
        : summary?.operation == StellarOperation.changeTrust
        ? null
        : summary?.amountOrLimit;
    final memo = item != null
        ? item.memoValue ?? item.memoValueBase64
        : summary?.memo.value;
    final memoType = item?.memoType ?? summary?.memo.type;
    final from = item?.source.baseAccount ?? id?.source;
    final to =
        item?.destination?.baseAccount ?? summary?.destination?.baseAccount;
    final mux = item?.destination?.muxedId ?? summary?.destination?.muxedId;
    final op = item?.operation ?? summary?.operation.name;
    final title = switch (op) {
      'payment' =>
        to == accountId ? l.historyTransferReceived : l.historyTransferSent,
      'create_account' || 'createAccount' => l.stellarActivated,
      'change_trust' || 'changeTrust' => l.stellarTrustline,
      _ => op ?? l.transactionUnavailable,
    };
    final unit = asset is IssuedAsset ? asset.code : 'XLM';
    final details = review && sequence != null
        ? publicReviewDetails(network, hash, sequence)
        : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: HistoryDetailSection(
        children: [
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(title),
            subtitle: Text(status),
            children: [
              if (item != null)
                HistoryDetailRow(
                  label: l.stellarOperation,
                  value: row.key.index.toString(),
                ),
              if (amount != null)
                StellarLtrText(
                  stellarAmount(amount, l.transactionUnavailable, unit: unit),
                  label: l.amount,
                ),
              HistoryDetailRow(
                label: l.historyTimestampLabel,
                value: row.time.toLocal().toString(),
              ),
              if (from != null) StellarLtrText(from, label: l.historyFromLabel),
              if (item?.source.muxedId != null)
                StellarLtrText('ID ${item!.source.muxedId}'),
              if (to != null) StellarLtrText(to, label: l.historyToLabel),
              if (mux != null) StellarLtrText('ID $mux'),
              if (asset is IssuedAsset) ...[
                StellarLtrText(asset.code),
                StellarLtrText(asset.issuer, label: l.stellarIssuer),
              ],
              if (memo != null && memoType != StellarMemoType.none) ...[
                Text(
                  '${memoType?.name}${item?.memoValueBase64 != null ? ' (base64)' : ''}',
                ),
                MemoDisplay(memo),
              ],
              HistoryDetailRow(
                label: l.stellarFee,
                value: row.feeChargedStroops == null
                    ? l.transactionUnavailable
                    : stellarIsolate(
                        stellarAmount(
                          row.feeChargedStroops,
                          l.transactionUnavailable,
                        ),
                      ),
              ),
              if (sequence != null)
                StellarLtrText(sequence.toString(), label: l.stellarSequence),
              Text(l.historyTransactionHashLabel),
              StellarLtrText(hash),
              if (details != null) ...[
                SelectableText(
                  details.split('\n').last,
                  textDirection: TextDirection.ltr,
                ),
                Builder(
                  builder: (ctx) => TextButton.icon(
                    icon: const Icon(Icons.share_outlined),
                    label: Text(l.stellarShare),
                    onPressed: () {
                      final box = ctx.findRenderObject()! as RenderBox;
                      SharePlus.instance.share(
                        ShareParams(
                          text: details,
                          sharePositionOrigin:
                              box.localToGlobal(Offset.zero) & box.size,
                        ),
                      );
                    },
                  ),
                ),
                TextButton(
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (dialog) => AlertDialog(
                        scrollable: true,
                        title: Text(l.stellarUnresolved),
                        content: Text(l.stellarReview),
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
                    if (ok == true && context.mounted) await onReview();
                  },
                  child: Text(l.stellarReview),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
