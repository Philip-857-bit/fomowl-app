import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../constants/app_colors.dart';
import '../../../../models/stellar/values.dart';
import '../../../../services/bridge_service.dart';
import '../../../../services/stellar/account/stellar_receive_service.dart';
import '../../../../services/stellar/assets/stellar_pinned_assets.dart';
import '../../../../services/stellar/transfers/stellar_payment_input.dart';
import '../../../../services/stellar/transfers/stellar_swap_service.dart';
import '../../../../theme/app_chain_theme.dart';
import '../../widgets/send/send_primary_button.dart';
import '../review/stellar_confirmation.dart';
import '../send/stellar_token_selector_card.dart';
import '../widgets/block_reason_banner.dart';

Future<void> showStellarSwapSheet(
  BuildContext context, {
  required ReceiveTarget target,
  required DepositEvidence? evidence,
  required bool Function() current,
  IssuedAsset? initialAsset,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  backgroundColor: AppColors.cardDark,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
  ),
  builder: (_) => _StellarSwapSheet(
    target: target,
    evidence: evidence,
    current: current,
    initialAsset: initialAsset,
  ),
);

class _StellarSwapSheet extends StatefulWidget {
  final ReceiveTarget target;
  final DepositEvidence? evidence;
  final bool Function() current;
  final IssuedAsset? initialAsset;
  const _StellarSwapSheet({
    required this.target,
    required this.evidence,
    required this.current,
    this.initialAsset,
  });

  @override
  State<_StellarSwapSheet> createState() => _StellarSwapSheetState();
}

class _StellarSwapSheetState extends State<_StellarSwapSheet> {
  final _service = StellarSwapService();
  final _bridge = BridgeService();
  final _amount = TextEditingController();
  final _recipient = TextEditingController();
  late IssuedAsset? _sellAsset;
  late IssuedAsset? _buyAsset;
  int _tab = 0; // 0 = Swap, 1 = Bridge
  int _destChainId = 1; // Ethereum default
  bool _busy = false;
  String? _error;
  StellarSwapQuote? _swapQuote;
  BridgeQuote? _bridgeQuote;

  static const _destChains = <(int, String, String)>[
    (1, 'Ethereum', '0x0000000000000000000000000000000000000000'),
    (8453, 'Base', '0x0000000000000000000000000000000000000000'),
    (792703809, 'Solana', '11111111111111111111111111111111'),
    (728126428, 'TRON', 'T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb'),
  ];

  @override
  void initState() {
    super.initState();
    _sellAsset = widget.initialAsset;
    _buyAsset = widget.initialAsset == null
        ? pinnedUsdc(widget.target.network)
        : null;
  }

  @override
  void dispose() {
    _amount.dispose();
    _recipient.dispose();
    super.dispose();
  }

  Future<void> _fetchQuote() async {
    if (_busy) return;
    BigInt stroops;
    try {
      stroops = paymentUnits(_amount.text.trim());
    } catch (_) {
      setState(() => _error = 'Enter a valid amount.');
      return;
    }
    setState(() { _busy = true; _error = null; _swapQuote = null; _bridgeQuote = null; });
    try {
      if (_tab == 0) {
        if (_sellAsset == _buyAsset) {
          setState(() => _error = 'Choose two different assets.');
          return;
        }
        final q = await _service.quoteSameChainSwap(
          sellAsset: _sellAsset,
          buyAsset: _buyAsset,
          amountStroops: stroops.toString(),
          takerAddress: widget.target.address,
        );
        if (!mounted) return;
        setState(() {
          _swapQuote = q;
          if (q == null) _error = 'No Stellar swap route found for this pair.';
        });
      } else {
        final to = _recipient.text.trim();
        if (to.isEmpty) {
          setState(() => _error = 'Enter the destination wallet address.');
          return;
        }
        final dest = _destChains.firstWhere((c) => c.$1 == _destChainId);
        final q = await _bridge.getQuote(
          originChainId: BridgeService.stellarBridgeChainId,
          destinationChainId: dest.$1,
          originCurrency: formatStellarAssetId(_sellAsset),
          destinationCurrency: dest.$3,
          amountWei: stroops.toString(),
          walletAddress: widget.target.address,
          recipientAddress: to,
          commit: false,
        );
        if (!mounted) return;
        setState(() {
          _bridgeQuote = q;
          if (q == null) _error = _bridge.lastError ?? 'No bridge route found.';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to fetch quote right now.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _executeBridge() async {
    final to = _recipient.text.trim();
    if (_busy || to.isEmpty) return;
    BigInt stroops;
    try {
      stroops = paymentUnits(_amount.text.trim());
    } catch (_) {
      setState(() => _error = 'Enter a valid amount.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final dest = _destChains.firstWhere((c) => c.$1 == _destChainId);
      final committed = await _bridge.commitQuote(
        originChainId: BridgeService.stellarBridgeChainId,
        destinationChainId: dest.$1,
        originCurrency: formatStellarAssetId(_sellAsset),
        destinationCurrency: dest.$3,
        amountWei: stroops.toString(),
        walletAddress: widget.target.address,
        recipientAddress: to,
      );
      if (!mounted) return;
      if (committed == null || !committed.steps.any((s) => s.isStellarTransfer)) {
        setState(() => _error = _bridge.lastError ?? 'Bridge deposit could not be prepared.');
        return;
      }
      await _service.executeStellarBridgeDeposit(
        context: context,
        target: widget.target,
        quote: committed,
        current: widget.current,
        confirm: (r, ledger) => confirmStellarReview(context, r, ledger, changed: false),
      );
    } catch (_) {
      if (mounted) setState(() => _error = 'Bridge deposit could not be started.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chain = AppChainTheme.forNetworkKeyInContext(context, widget.target.network.networkKey);
    final labelStyle = GoogleFonts.inter(color: const Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.7);
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(context).viewInsets.bottom + 20),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(child: Text(_tab == 0 ? 'Swap on Stellar' : 'Bridge from Stellar', style: Theme.of(context).textTheme.titleLarge)),
                  CloseButton(onPressed: () => Navigator.pop(context)),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  for (final item in const [(0, 'Swap'), (1, 'Bridge')])
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: item.$1 == 0 ? 8 : 0),
                        child: ChoiceChip(
                          label: Center(child: Text(item.$2)),
                          selected: _tab == item.$1,
                          selectedColor: chain.primaryColor.withValues(alpha: 0.25),
                          onSelected: (_) => setState(() { _tab = item.$1; _error = null; _swapQuote = null; _bridgeQuote = null; }),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text('FROM', style: labelStyle),
              const SizedBox(height: 8),
              StellarTokenSelectorCard(
                network: widget.target.network,
                usdc: _sellAsset == pinnedUsdc(widget.target.network),
                asset: _sellAsset,
                evidence: widget.evidence,
                accentColor: chain.accentColor,
                onSelectUsdc: (v) => setState(() => _sellAsset = v ? pinnedUsdc(widget.target.network) : null),
                onSelectAsset: (a) => setState(() { _sellAsset = a; _swapQuote = null; _bridgeQuote = null; }),
              ),
              const SizedBox(height: 14),
              Text(_tab == 0 ? 'TO' : 'DESTINATION CHAIN', style: labelStyle),
              const SizedBox(height: 8),
              if (_tab == 0)
                StellarTokenSelectorCard(
                  network: widget.target.network,
                  usdc: _buyAsset == pinnedUsdc(widget.target.network),
                  asset: _buyAsset,
                  evidence: widget.evidence,
                  accentColor: chain.accentColor,
                  onSelectUsdc: (v) => setState(() => _buyAsset = v ? pinnedUsdc(widget.target.network) : null),
                  onSelectAsset: (a) => setState(() { _buyAsset = a; _swapQuote = null; }),
                )
              else ...[
                DropdownButtonFormField<int>(
                  initialValue: _destChainId,
                  dropdownColor: AppColors.cardDark,
                  decoration: InputDecoration(filled: true, fillColor: const Color(0xFF13161B), border: OutlineInputBorder(borderRadius: BorderRadius.circular(14))),
                  items: [for (final c in _destChains) DropdownMenuItem(value: c.$1, child: Text(c.$2))],
                  onChanged: (v) => setState(() { if (v != null) _destChainId = v; _bridgeQuote = null; }),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _recipient,
                  decoration: InputDecoration(hintText: 'Destination wallet address', filled: true, fillColor: const Color(0xFF13161B), border: OutlineInputBorder(borderRadius: BorderRadius.circular(14))),
                ),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(hintText: 'Amount (${_sellAsset?.code ?? 'XLM'})', filled: true, fillColor: const Color(0xFF13161B), border: OutlineInputBorder(borderRadius: BorderRadius.circular(14))),
              ),
              if (_swapQuote != null) ...[
                const SizedBox(height: 12),
                Text('Estimated output: ${formatStroopsDecimal(_swapQuote!.amountOut)} ${_buyAsset?.code ?? 'XLM'} via ${_swapQuote!.protocol}', style: GoogleFonts.inter(color: Colors.white70, fontSize: 13)),
              ],
              if (_bridgeQuote != null) ...[
                const SizedBox(height: 12),
                Text('Route: ${_bridgeQuote!.routeProviderLabel} · ETA ${_bridgeQuote!.arrivalLabel}', style: GoogleFonts.inter(color: Colors.white70, fontSize: 13)),
              ],
              if (_error != null) ...[const SizedBox(height: 12), BlockReasonBanner(_error!)],
              const SizedBox(height: 16),
              SendPrimaryButton(
                label: _tab == 1 && _bridgeQuote != null ? 'Bridge with Memo' : 'Get Quote',
                isLoading: _busy,
                gradient: chain.buttonGradient,
                shadowColor: chain.accentColor,
                onPressed: _tab == 1 && _bridgeQuote != null ? _executeBridge : _fetchQuote,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
