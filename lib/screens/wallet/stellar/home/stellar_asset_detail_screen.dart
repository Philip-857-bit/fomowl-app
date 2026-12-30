import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../constants/app_colors.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/stellar/network.dart';
import '../../../../models/stellar/values.dart';
import '../../../../models/token.dart';
import '../../../../models/token_market_data.dart';
import '../../../../services/stellar/account/stellar_activation.dart';
import '../../../../services/stellar/account/stellar_home_balance_service.dart';
import '../../../../services/stellar/account/stellar_receive_service.dart';
import '../../../../services/stellar/assets/stellar_pinned_assets.dart';
import '../../../../theme/app_chain_theme.dart';
import '../../../../utils/toast_utils.dart';
import '../../../../utils/value_formatter.dart';
import '../../widgets/token_detail/price_overview.dart';
import '../../widgets/token_detail/timeframe_selector.dart';
import '../../widgets/token_detail/token_actions_row.dart';
import '../../widgets/token_detail/token_chart_card.dart';
import '../../widgets/token_detail/token_detail_header.dart';
import '../../widgets/token_detail/token_info_table.dart';
import '../../../swap/logic/stellar_swap_adapter.dart';
import '../../../swap/swap_screen.dart';
import '../history/stellar_history_screen.dart';
import '../receive/stellar_receive_screen.dart';
import '../send/stellar_send_screen.dart';
import '../usdc_setup/usdc_setup_sheet.dart';
import '../usdc_setup/usdc_setup_view_model.dart';
import '../widgets/block_reason_banner.dart';
import '../widgets/stellar_ltr_text.dart';

class StellarAssetDetailScreen extends StatefulWidget {
  final ReceiveTarget target;
  final bool isUsdc;
  final IssuedAsset? issuedAsset;
  final StellarHomeSnapshot? initialSnapshot;
  final List<double>? initialChartData;
  const StellarAssetDetailScreen({
    super.key,
    required this.target,
    required this.isUsdc,
    this.issuedAsset,
    this.initialSnapshot,
    this.initialChartData,
  });
  @override
  State<StellarAssetDetailScreen> createState() => _StellarAssetDetailScreenState();
}

class _StellarAssetDetailScreenState extends State<StellarAssetDetailScreen> {
  static const _timeframes = ['5M', '1H', '1D', '1W', '1M', '1Y'];
  final _service = StellarHomeBalanceService();
  StellarHomeSnapshot? _snapshot;
  TokenMarketData? _marketData;
  List<double> _priceData = const [];
  String _selectedTimeframe = '1D';
  bool _isFavorite = false, _loading = false, _loadingChart = false;

  IssuedAsset? get _issued =>
      widget.issuedAsset ?? (widget.isUsdc ? pinnedUsdc(widget.target.network) : null);
  StellarAssetMeta? get _meta =>
      _issued == null ? null : stellarAssetMeta(widget.target.network, _issued!);
  String? get _coinId => _issued == null ? 'stellar' : _meta?.coinGeckoId;

  @override
  void initState() {
    super.initState();
    _snapshot = widget.initialSnapshot;
    if (widget.initialChartData != null) {
      _priceData = widget.initialChartData!;
    } else if (_coinId != null) {
      _fetchChart();
    }
    if (_snapshot == null) _refresh();
  }

  @override
  void dispose() { _service.dispose(); super.dispose(); }

  Future<void> _refresh() async {
    if (_loading) return;
    setState(() => _loading = true);
    final next = await _service.loadTarget(widget.target);
    final market = _coinId == null
        ? null
        : await _service.loadMarketData(widget.isUsdc, coinGeckoId: _coinId);
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (next != null) _snapshot = next;
      if (market != null) _marketData = market;
    });
  }

  Future<void> _fetchChart() async {
    if (_coinId == null) return;
    setState(() => _loadingChart = true);
    final data = await _service.loadPriceHistory(
      widget.isUsdc,
      coinGeckoId: _coinId,
      timeframe: _selectedTimeframe,
    );
    if (!mounted) return;
    setState(() { _loadingChart = false; _priceData = data; });
  }

  bool _current() => mounted && _service.isCurrent(widget.target, widget.target.wallet);
  String _formatUsd(double? value) => value == null
      ? '--'
      : ValueFormatter.formatCurrencyWithGrouping(Decimal.parse(value.toStringAsFixed(6)));
  String _formatSupply(double? v) => v == null || !v.isFinite || v <= 0 ? '--'
      : v >= 1e9 ? '${(v / 1e9).toStringAsFixed(2)}B'
      : v >= 1e6 ? '${(v / 1e6).toStringAsFixed(2)}M'
      : v >= 1e3 ? '${(v / 1e3).toStringAsFixed(2)}K'
      : v.toStringAsFixed(0);
  String _explorerBase() => widget.target.network == StellarNetwork.pubnet
      ? 'https://stellar.expert/explorer/public'
      : 'https://stellar.expert/explorer/testnet';

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final s = _snapshot;
    final issued = _issued;
    final held = issued == null ? null : s?.findIssued(issued);
    final symbol = issued?.code ?? 'XLM';
    final name = issued == null ? 'Stellar' : (_meta?.displayName ?? held?.displayName ?? issued.code);
    final stroops = issued == null ? s?.xlmBalanceStroops : held?.balanceStroops;
    final usd = issued == null ? s?.xlmValueUsd : held?.valueUsd;
    final priceUsd = issued == null ? s?.xlmPriceUsd : held?.priceUsd;
    final change = issued == null ? s?.xlmChange24h : held?.change24h;
    final isTestnet = widget.target.network == StellarNetwork.testnet;
    final chain = AppChainTheme.forNetworkKeyInContext(context, widget.target.network.networkKey);
    final networkLabel = isTestnet ? 'Stellar · ${l.stellarTestnet}' : 'Stellar';
    final now = DateTime.now();
    final setup = issued == null ? null : setupPreview(widget.target, s?.evidence, now, asset: issued);
    final removal = issued == null ? null : removalPreview(widget.target, s?.evidence, now, asset: issued);
    final displayToken = Token(
      symbol: symbol, name: name, decimals: 7,
      balance: stroops == null ? 0 : stroops.toDouble() / 1e7,
      valueUsd: usd ?? 0, priceUsd: priceUsd ?? 0,
      changePercent24h: change ?? 0,
      networkKey: widget.target.network.networkKey,
    );
    final rows = <TokenInfoRowData>[
      TokenInfoRowData(label: 'Name', value: name),
      TokenInfoRowData(label: 'Ticker', value: symbol),
      TokenInfoRowData(
        label: 'Network', value: networkLabel,
        trailing: IconButton(
          icon: const Icon(Icons.open_in_new, color: Colors.white54, size: 16),
          padding: EdgeInsets.zero, constraints: const BoxConstraints(),
          onPressed: () => launchUrl(Uri.parse('${_explorerBase()}/account/${widget.target.address}'), mode: LaunchMode.externalApplication),
        ),
      ),
      if (issued != null)
        TokenInfoRowData(
          label: l.stellarIssuer,
          value: '${issued.issuer.substring(0, 6)}...${issued.issuer.substring(issued.issuer.length - 4)}',
          trailing: IconButton(
            icon: const Icon(Icons.copy, color: Colors.white54, size: 16),
            padding: EdgeInsets.zero, constraints: const BoxConstraints(),
            onPressed: () { Clipboard.setData(ClipboardData(text: issued.issuer)); ToastUtils.showSuccess(l.copiedToClipboard); },
          ),
        ),
      const TokenInfoRowData(label: 'Decimals', value: '7'),
      TokenInfoRowData(
        label: l.balance,
        value: stroops == null ? l.transactionUnavailable : stellarAmount(stroops, l.transactionUnavailable, unit: symbol),
      ),
      if (issued == null) ...[
        TokenInfoRowData(label: l.stellarReserve, value: s?.reserves == null ? l.transactionUnavailable : stellarAmount(s!.reserves!.minimum, l.transactionUnavailable)),
        TokenInfoRowData(label: l.stellarSpendable, value: s?.reserves == null ? l.transactionUnavailable : stellarAmount(s!.reserves!.spendable, l.transactionUnavailable)),
      ],
      TokenInfoRowData(label: 'Market Cap', value: _formatSupply(_marketData?.marketCapUsd)),
      TokenInfoRowData(label: 'Total Supply', value: _formatSupply(_marketData?.totalSupply)),
      TokenInfoRowData(label: 'Circulating Supply', value: _formatSupply(_marketData?.circulatingSupply)),
    ];
    final actions = <TokenActionData>[
      TokenActionData(
        icon: Icons.south_rounded, label: l.receive,
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => StellarReceiveScreen(target: widget.target, initialUsdc: widget.isUsdc, initialAsset: issued),
        )),
      ),
      TokenActionData(
        icon: Icons.north_rounded, label: l.send,
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => StellarSendScreen(target: widget.target, initialUsdc: widget.isUsdc, initialAsset: issued, initialEvidence: s?.evidence),
        )),
      ),
      TokenActionData(
        icon: Icons.swap_horiz_rounded, label: 'Swap',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => SwapScreen(
              showBottomNavigation: false,
              stellarContext: StellarSwapLaunchContext(
                target: widget.target,
                evidence: s?.evidence,
                current: _current,
                initialAsset: issued,
              ),
            ),
          ),
        ),
      ),
      TokenActionData(
        icon: Icons.history_rounded, label: l.history,
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => StellarHistoryScreen(target: widget.target),
        )),
      ),
      if (issued != null && setup?.state == SetupState.absent && s?.evidence != null)
        TokenActionData(
          icon: Icons.verified_user_outlined, label: 'Enable',
          onTap: () => showStellarAssetSetup(context, widget.target, s!.evidence!, _current, asset: issued),
        )
      else if (issued != null && held != null && removal?.block == null && s?.evidence != null)
        TokenActionData(
          icon: Icons.link_off_rounded, label: 'Disable',
          onTap: () => showStellarAssetRemoval(context, widget.target, s!.evidence!, _current, asset: issued),
        ),
    ];

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          Positioned(
            top: 0, left: 0, right: 0, height: 230,
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [chain.primaryColor.withValues(alpha: 0.35), Colors.transparent],
                  begin: Alignment.topCenter, end: Alignment.bottomCenter,
                ),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                TokenDetailHeader(
                  token: displayToken, isFavorite: _isFavorite,
                  customChainBadgeAsset: issued != null ? 'assets/images/chains/stellar.svg' : null,
                  onBack: () => Navigator.pop(context),
                  onToggleFavorite: () => setState(() => _isFavorite = !_isFavorite),
                ),
                Expanded(
                  child: RefreshIndicator(
                    color: chain.accentColor,
                    onRefresh: _refresh,
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          PriceOverview(
                            priceText: _formatUsd(priceUsd),
                            changeText: change == null ? '—' : '${change >= 0 ? '+' : ''}${change.toStringAsFixed(2)}%',
                            holdingsText: _formatUsd(usd),
                            isPositiveChange: change != null && change >= 0,
                          ),
                          const SizedBox(height: 20),
                          TokenChartCard(isLoading: _loadingChart, data: _priceData),
                          const SizedBox(height: 16),
                          TimeframeSelector(
                            timeframes: _timeframes, selected: _selectedTimeframe,
                            onSelected: (tf) { setState(() => _selectedTimeframe = tf); _fetchChart(); },
                          ),
                          const SizedBox(height: 20),
                          TokenActionsRow(actions: actions, accentColor: chain.accentColor),
                          if (s?.activation == ActivationState.unactivated) ...[
                            const SizedBox(height: 16), BlockReasonBanner(l.stellarFirst),
                          ] else if (s?.unavailable == true) ...[
                            const SizedBox(height: 16), BlockReasonBanner(l.stellarUnknown),
                          ] else if (held != null && !held.verified) ...[
                            const SizedBox(height: 16),
                            const BlockReasonBanner('Unverified Stellar asset. Confirm the issuer before sending.'),
                          ],
                          const SizedBox(height: 24),
                          TokenInfoTable(rows: rows),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
