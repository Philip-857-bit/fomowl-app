import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../../constants/app_colors.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../services/blockchain_service.dart';
import '../../../../services/stellar/account/stellar_receive_service.dart';
import '../../../../services/stellar/history/stellar_history_session.dart';
import '../../../../services/stellar/history/stellar_history_service.dart';
import '../../widgets/send/send_header.dart';
import '../receive/stellar_receive_screen.dart';
import '../widgets/block_reason_banner.dart';
import '../widgets/network_badge.dart';
import 'stellar_history_tile.dart';

class StellarHistoryOption extends StatelessWidget {
  final String wallet;
  const StellarHistoryOption(this.wallet, {super.key});
  @override
  Widget build(BuildContext context) => StellarReceiveOptions(
    wallet,
    historyBuilder: (target) => StellarHistoryScreen(target: target),
  );
}

class StellarHistoryScreen extends StatefulWidget {
  final ReceiveTarget target;
  const StellarHistoryScreen({super.key, required this.target});
  @override
  State<StellarHistoryScreen> createState() => _HistoryState();
}

class _HistoryState extends State<StellarHistoryScreen> {
  final visibility = StellarReceiveService();
  late final StellarHistorySession session;
  HistoryView? view;
  bool loading = false, failed = false;
  bool current() =>
      mounted &&
      visibility.current(
        widget.target,
        context.read<BlockchainService>().activeWalletAddress,
      );
  @override
  void initState() {
    super.initState();
    session = StellarHistorySession(widget.target, current);
    visibility.runtime.addListener(_changed);
    unawaited(load());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    visibility.runtime.removeListener(_changed);
    session.dispose();
    visibility.dispose();
    super.dispose();
  }

  Future<void> load({bool older = false}) async {
    if (loading || !session.active) return;
    setState(() {
      loading = true;
      failed = false;
    });
    try {
      final next = await session.load(older: older);
      if (session.active) view = next;
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final wallet = context.select<BlockchainService, String>(
      (b) => b.activeWalletAddress,
    );
    final data = view;
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            SendHeader(
              title: l.transactionHistory,
              onBack: () => Navigator.pop(context),
            ),
            if (!session.active || !visibility.current(widget.target, wallet))
              Text(l.transactionUnavailable)
            else
              Expanded(
                child: RefreshIndicator(
                  onRefresh: load,
                  child: ListView(
                    padding: const EdgeInsets.all(20),
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      Row(
                        children: [
                          Expanded(child: NetworkBadge(widget.target.network)),
                          IconButton(
                            onPressed: loading ? null : () => load(),
                            tooltip: l.refresh,
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                      if (loading) const LinearProgressIndicator(),
                      if (failed || data?.historyUnavailable == true)
                        BlockReasonBanner(l.historyReceiptLoadError),
                      if (data != null) ...[
                        if (data.journalUnavailable)
                          BlockReasonBanner(l.stellarJournal),
                        if (data.olderMayBeMissing ||
                            data.conflictingOperations)
                          BlockReasonBanner(l.stellarLimited),
                        if (data.rows.isEmpty &&
                            !data.historyUnavailable &&
                            !data.journalUnavailable)
                          Text(l.walletHistoryEmpty),
                        for (final row in data.rows)
                          StellarHistoryTile(
                            key: ValueKey(row.key),
                            row: row,
                            accountId: widget.target.address,
                            network: widget.target.network,
                            onReview: () async {
                              if (!session.active || row.local == null) return;
                              try {
                                await session.markReviewed(row.local!);
                                await load();
                              } catch (_) {
                                if (mounted) setState(() => failed = true);
                              }
                            },
                          ),
                        if (data.more)
                          TextButton(
                            onPressed: loading ? null : () => load(older: true),
                            child: Text(l.stellarOlder),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
