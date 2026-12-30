import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../models/stellar/values.dart';
import '../../../../services/stellar/account/stellar_home_balance_service.dart';
import '../../../../services/stellar/account/stellar_receive_service.dart';
import '../../../../services/stellar/assets/stellar_trustline_policy.dart';
import '../../../../utils/toast_utils.dart';
import '../../../swap/logic/stellar_swap_adapter.dart';
import '../../../swap/swap_screen.dart';
import '../../widgets/token_detail/token_actions_row.dart';
import '../../widgets/token_detail/token_info_table.dart';
import '../history/stellar_history_screen.dart';
import '../receive/stellar_receive_screen.dart';
import '../send/stellar_send_screen.dart';
import '../usdc_setup/usdc_setup_sheet.dart';
import '../usdc_setup/usdc_setup_view_model.dart';
import '../widgets/stellar_ltr_text.dart';

List<TokenInfoRowData> buildStellarAssetInfoRows({
  required AppLocalizations l,
  required String name,
  required String symbol,
  required String networkLabel,
  required String explorerBase,
  required String accountAddress,
  required IssuedAsset? issued,
  required BigInt? stroops,
  required StellarHomeSnapshot? snapshot,
  required String Function(double?) formatSupply,
  required double? marketCapUsd,
  required double? totalSupply,
  required double? circulatingSupply,
}) => <TokenInfoRowData>[
  TokenInfoRowData(label: 'Name', value: name),
  TokenInfoRowData(label: 'Ticker', value: symbol),
  TokenInfoRowData(
    label: 'Network',
    value: networkLabel,
    trailing: IconButton(
      icon: const Icon(Icons.open_in_new, color: Colors.white54, size: 16),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(),
      onPressed: () => launchUrl(
        Uri.parse('$explorerBase/account/$accountAddress'),
        mode: LaunchMode.externalApplication,
      ),
    ),
  ),
  if (issued != null)
    TokenInfoRowData(
      label: l.stellarIssuer,
      value:
          '${issued.issuer.substring(0, 6)}...${issued.issuer.substring(issued.issuer.length - 4)}',
      trailing: IconButton(
        icon: const Icon(Icons.copy, color: Colors.white54, size: 16),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(),
        onPressed: () {
          Clipboard.setData(ClipboardData(text: issued.issuer));
          ToastUtils.showSuccess(l.copiedToClipboard);
        },
      ),
    ),
  const TokenInfoRowData(label: 'Decimals', value: '7'),
  TokenInfoRowData(
    label: l.balance,
    value: stroops == null
        ? l.transactionUnavailable
        : stellarAmount(stroops, l.transactionUnavailable, unit: symbol),
  ),
  if (issued == null) ...[
    TokenInfoRowData(
      label: l.stellarReserve,
      value: snapshot?.reserves == null
          ? l.transactionUnavailable
          : stellarAmount(
              snapshot!.reserves!.minimum,
              l.transactionUnavailable,
            ),
    ),
    TokenInfoRowData(
      label: l.stellarSpendable,
      value: snapshot?.reserves == null
          ? l.transactionUnavailable
          : stellarAmount(
              snapshot!.reserves!.spendable,
              l.transactionUnavailable,
            ),
    ),
  ],
  TokenInfoRowData(label: 'Market Cap', value: formatSupply(marketCapUsd)),
  TokenInfoRowData(label: 'Total Supply', value: formatSupply(totalSupply)),
  TokenInfoRowData(
    label: 'Circulating Supply',
    value: formatSupply(circulatingSupply),
  ),
];

List<TokenActionData> buildStellarAssetActions({
  required BuildContext context,
  required AppLocalizations l,
  required ReceiveTarget target,
  required bool isUsdc,
  required IssuedAsset? issued,
  required StellarHomeSnapshot? snapshot,
  required StellarHeldAsset? held,
  required SetupState? setupState,
  required TrustlineBlock? removalBlock,
  required bool Function() current,
}) => <TokenActionData>[
  TokenActionData(
    icon: Icons.south_rounded,
    label: l.receive,
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => StellarReceiveScreen(
          target: target,
          initialUsdc: isUsdc,
          initialAsset: issued,
        ),
      ),
    ),
  ),
  TokenActionData(
    icon: Icons.north_rounded,
    label: l.send,
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => StellarSendScreen(
          target: target,
          initialUsdc: isUsdc,
          initialAsset: issued,
          initialEvidence: snapshot?.evidence,
        ),
      ),
    ),
  ),
  TokenActionData(
    icon: Icons.swap_horiz_rounded,
    label: 'Swap',
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SwapScreen(
          showBottomNavigation: false,
          stellarContext: StellarSwapLaunchContext(
            target: target,
            evidence: snapshot?.evidence,
            current: current,
            initialAsset: issued,
          ),
        ),
      ),
    ),
  ),
  TokenActionData(
    icon: Icons.history_rounded,
    label: l.history,
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => StellarHistoryScreen(target: target),
      ),
    ),
  ),
  if (issued != null &&
      setupState == SetupState.absent &&
      snapshot?.evidence != null)
    TokenActionData(
      icon: Icons.verified_user_outlined,
      label: 'Enable',
      onTap: () => showStellarAssetSetup(
        context,
        target,
        snapshot!.evidence!,
        current,
        asset: issued,
      ),
    )
  else if (issued != null &&
      held != null &&
      removalBlock == null &&
      snapshot?.evidence != null)
    TokenActionData(
      icon: Icons.link_off_rounded,
      label: 'Disable',
      onTap: () => showStellarAssetRemoval(
        context,
        target,
        snapshot!.evidence!,
        current,
        asset: issued,
      ),
    ),
];
