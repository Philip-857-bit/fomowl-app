import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../../../../constants/app_colors.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../services/blockchain_service.dart';
import '../../../../services/stellar/account/stellar_receive_service.dart';
import '../../../../services/stellar/history/stellar_history_merge.dart';
import '../../../../services/stellar/history/stellar_history_session.dart';
import '../../../../services/stellar/history/stellar_history_service.dart';
import '../../../../theme/app_chain_theme.dart';
import '../receive/stellar_receive_screen.dart';
import '../widgets/block_reason_banner.dart';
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
  static const _filters = ['all', 'receive', 'send', 'swap'];
  final visibility = StellarReceiveService();
  late final StellarHistorySession session;
  HistoryView? view;
  String _selectedType = 'all';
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

  bool _matchesFilter(HistoryRow row) {
    if (_selectedType == 'all') return true;
    final op = row.ledgerItem?.operation ?? '';
    if (_selectedType == 'swap') {
      return op.contains('path_payment') || op.contains('swap');
    }
    if (_selectedType == 'send') {
      return row.local != null ||
          row.ledgerItem?.source.baseAccount == widget.target.address;
    }
    if (_selectedType == 'receive') {
      return row.ledgerItem?.destination?.baseAccount == widget.target.address;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final accent = context.chainTheme.accentColor;
    final wallet = context.select<BlockchainService, String>(
      (b) => b.activeWalletAddress,
    );
    final data = view;
    final filtered = data == null
        ? const <HistoryRow>[]
        : data.rows.where(_matchesFilter).toList();
    final unavailable = failed || data?.historyUnavailable == true;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          l.transactionHistory,
          style: GoogleFonts.outfit(
            fontSize: 20,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
        ),
        actions: [
          IconButton(
            onPressed: loading ? null : () => load(),
            tooltip: l.refresh,
            icon: const Icon(Icons.refresh, color: Colors.white70),
          ),
        ],
      ),
      body: SafeArea(
        child: !session.active || !visibility.current(widget.target, wallet)
            ? Center(
                child: Text(
                  l.transactionUnavailable,
                  style: GoogleFonts.outfit(color: Colors.white54),
                ),
              )
            : Column(
                children: [
                  SizedBox(
                    height: 44,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      itemCount: _filters.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, index) {
                        final type = _filters[index];
                        final selected = _selectedType == type;
                        final label = switch (type) {
                          'receive' => l.receive,
                          'send' => l.send,
                          'swap' => l.swap,
                          _ => 'All',
                        };
                        return ChoiceChip(
                          label: Text(label),
                          selected: selected,
                          selectedColor: accent.withValues(alpha: 0.2),
                          backgroundColor: AppColors.cardDark,
                          labelStyle: GoogleFonts.outfit(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: selected ? accent : Colors.white70,
                          ),
                          side: BorderSide(
                            color: selected
                                ? accent.withValues(alpha: 0.5)
                                : Colors.white12,
                          ),
                          onSelected: (_) =>
                              setState(() => _selectedType = type),
                        );
                      },
                    ),
                  ),
                  if (loading)
                    LinearProgressIndicator(
                      minHeight: 2,
                      color: accent,
                      backgroundColor: Colors.transparent,
                    ),
                  Expanded(
                    child: RefreshIndicator(
                      color: accent,
                      onRefresh: load,
                      child: ListView(
                        padding: const EdgeInsets.all(20),
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          if (unavailable)
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: AppColors.cardDark,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.08),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.cloud_off_rounded,
                                    color: accent,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      l.historyReceiptLoadError,
                                      style: GoogleFonts.outfit(
                                        color: Colors.white70,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: loading ? null : () => load(),
                                    child: Text(
                                      l.retry,
                                      style: TextStyle(color: accent),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (data != null) ...[
                            if (data.journalUnavailable)
                              BlockReasonBanner(l.stellarJournal),
                            if (!unavailable &&
                                (data.olderMayBeMissing ||
                                    data.conflictingOperations))
                              BlockReasonBanner(l.stellarLimited),
                            if (filtered.isEmpty &&
                                !unavailable &&
                                !loading &&
                                !data.journalUnavailable)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 72,
                                ),
                                child: Column(
                                  children: [
                                    Icon(
                                      Icons.receipt_long_outlined,
                                      size: 56,
                                      color: Colors.white.withValues(
                                        alpha: 0.2,
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    Text(
                                      l.walletHistoryEmpty,
                                      style: GoogleFonts.outfit(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                        color: Colors.white54,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ],
                                ),
                              ),
                            for (final row in filtered)
                              StellarHistoryTile(
                                key: ValueKey(row.key),
                                row: row,
                                accountId: widget.target.address,
                                network: widget.target.network,
                                onReview: () async {
                                  if (!session.active || row.local == null) {
                                    return;
                                  }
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
                                onPressed: loading
                                    ? null
                                    : () => load(older: true),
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
