import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../../config/app_environment.dart';
import '../../constants/app_colors.dart';
import '../../features/shell/app_shell_controller.dart';
import '../../l10n/app_localizations.dart';
import '../../models/chain.dart';
import '../../models/network_entry.dart';
import '../../models/patch_status_snapshot.dart';
import '../../models/wallet_account.dart';
import '../../services/app_patch_service.dart';
import '../../services/blockchain_service.dart';
import '../../services/currency_controller.dart';
import '../../services/stellar/account/stellar_receive_service.dart';
import '../../services/storage_service.dart';
import '../../services/wallet_service.dart';
import '../../services/language_controller.dart';
import '../../utils/app_error_utils.dart';
import '../../utils/language_utils.dart';
import '../../utils/sensitive_access_guard.dart';

import '../../theme/app_chain_theme.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/bottom_navigation.dart';
import '../admin/admin_dashboard_screen.dart';
import '../home/widgets/network_selector_sheet.dart';
import '../onboarding/language_selection_screen.dart';
import 'widgets/settings_group_card.dart';
import 'widgets/bitcoin_network_preference_tile.dart';
import 'widgets/settings_item_tile.dart';
import 'widgets/settings_section_header.dart';
import 'widgets/settings_wallet_header_card.dart';
import 'widgets/stellar_network_preference_tile.dart';
import 'widgets/wallet_theme_selector_sheet.dart';

class DecentralizedProfileScreen extends StatefulWidget {
  const DecentralizedProfileScreen({
    super.key,
    this.showBottomNavigation = true,
    this.walletService,
    this.storageService,
  });

  final bool showBottomNavigation;
  final WalletService? walletService;
  final StorageService? storageService;

  @override
  State<DecentralizedProfileScreen> createState() =>
      _DecentralizedProfileScreenState();
}

class _DecentralizedProfileScreenState
    extends State<DecentralizedProfileScreen> {
  late final WalletService _walletService;
  late final StorageService _storageService;

  void _closeStandaloneSettings() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
      return;
    }
    navigator.pushReplacementNamed(
      '/shell',
      arguments: AppShellTab.wallet.index,
    );
  }

  String _walletName = 'Main Wallet';
  String _walletAddress = '--';
  String _currency = 'USD';
  bool _loading = true;
  Set<ChainFamily> _enabledFamilies = {ChainFamily.evm};
  WalletOrigin _walletOrigin = WalletOrigin.derived;
  Set<ChainFamily> _supportedFamilies = {ChainFamily.evm};
  String _canonicalWalletAddress = '';
  ChainFamily _displayedFamily = ChainFamily.evm;
  BlockchainService? _blockchain;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _walletService = widget.walletService ?? WalletService();
    _storageService = widget.storageService ?? StorageService();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final blockchain = Provider.of<BlockchainService>(context, listen: false);
    if (!identical(_blockchain, blockchain)) {
      _blockchain?.removeListener(_handleBlockchainChange);
      _blockchain = blockchain;
      _blockchain?.addListener(_handleBlockchainChange);
    }
  }

  @override
  void dispose() {
    _blockchain?.removeListener(_handleBlockchainChange);
    super.dispose();
  }

  void _handleBlockchainChange() {
    if (!mounted) return;
    final nextActive =
        _blockchain?.activeWalletAddress.trim().toLowerCase() ?? '';
    final nextFamily = _blockchain?.activeFamily ?? ChainFamily.evm;
    if (nextActive.isEmpty ||
        (nextActive == _canonicalWalletAddress.toLowerCase() &&
            nextFamily == _displayedFamily &&
            _blockchain!.enabledFamilies.length == _enabledFamilies.length &&
            _blockchain!.enabledFamilies.every(_enabledFamilies.contains) &&
            _blockchain!.activeWalletSupportedFamilies.length ==
                _supportedFamilies.length &&
            _blockchain!.activeWalletSupportedFamilies.every(
              _supportedFamilies.contains,
            ))) {
      return;
    }
    // Active wallet changed from another tab — refresh the settings header.
    _load();
  }

  Widget _valueTrailing(String value) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: GoogleFonts.outfit(
            color: AppColors.textSecondary,
            fontSize: 15,
            fontWeight: FontWeight.w400,
          ),
        ),
        const SizedBox(width: 6),
        Icon(
          Icons.arrow_forward_ios_rounded,
          color: AppColors.textSecondary.withValues(alpha: 0.9),
          size: 13,
        ),
      ],
    );
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final walletName = await _storageService.getWalletName();
    final canonicalWalletAddress = await _walletService
        .getCurrentWalletAddress();
    final currency = await _storageService.getCurrency();
    final savedFamilies = await _storageService.getEnabledChainFamilies();
    final activeAccount = await _walletService.getActiveWalletAccount();
    final activeFamily = _blockchain?.activeFamily ?? ChainFamily.evm;
    final walletAddress =
        activeAccount?.getWalletAddressForFamily(activeFamily) ??
        canonicalWalletAddress;

    if (!mounted || generation != _loadGeneration) return;

    // Determine which network families this wallet actually supports.
    // Private-key imports are EVM-only. Seed-phrase wallets have all 3 families.
    final origin = activeAccount?.origin ?? WalletOrigin.derived;
    final supported = activeAccount?.supportedFamilies ?? {ChainFamily.evm};

    setState(() {
      _walletName = walletName ?? 'Main Wallet';
      _walletAddress = walletAddress ?? '--';
      _currency = currency;
      _enabledFamilies = savedFamilies ?? {ChainFamily.evm};
      _walletOrigin = origin;
      _supportedFamilies = supported;
      _canonicalWalletAddress = canonicalWalletAddress ?? '';
      _displayedFamily = activeFamily;
      _loading = false;
    });
    // Keep the global wallet context fresh so the network selector and other
    // tabs filter correctly when the user lands on this tab first.
    _blockchain?.setActiveWalletContext(
      address: canonicalWalletAddress ?? '',
      supportedFamilies: supported,
    );
  }

  Future<void> _toggleFamily(ChainFamily family) async {
    final blockchain = context.read<BlockchainService>();
    final updated = Set<ChainFamily>.of(blockchain.enabledFamilies);
    if (updated.contains(family)) {
      if (updated.length == 1) return; // must keep at least one
      updated.remove(family);
    } else {
      updated.add(family);
    }
    setState(() => _enabledFamilies = updated);
    await blockchain.setEnabledFamilies(updated);
  }

  String _currencyDisplayName(String code, AppLocalizations l) {
    switch (code) {
      case 'USD':
        return l.currencyUsd;
      case 'EUR':
        return l.currencyEur;
      case 'GBP':
        return l.currencyGbp;
      case 'NGN':
        return l.currencyNgn;
      default:
        return code;
    }
  }

  Future<void> _pickCurrency() async {
    final l = AppLocalizations.of(context);
    final currencyController = context.read<CurrencyController>();
    final options = <String>['USD', 'EUR', 'GBP', 'NGN'];
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.cardDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              l.currency,
              style: GoogleFonts.outfit(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            for (final item in options)
              ListTile(
                title: Text(
                  _currencyDisplayName(item, l),
                  style: GoogleFonts.outfit(color: Colors.white),
                ),
                trailing: _currency == item
                    ? const Icon(Icons.check_circle, color: AppColors.accentRed)
                    : null,
                onTap: () => Navigator.pop(ctx, item),
              ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
    if (selected == null || selected == _currency) return;
    if (!mounted) return;
    await currencyController.setCurrencyCode(selected);
    if (!mounted) return;
    setState(() => _currency = selected);
  }

  Future<void> _showNetworkSheet() async {
    final blockchain = Provider.of<BlockchainService>(context, listen: false);
    final stellarTargets = blockchain.stellarNetworkEnabled
        ? await StellarReceiveService().choices(_canonicalWalletAddress)
        : const <ReceiveTarget>[];
    if (!mounted) return;
    final admittedStellar = {for (final t in stellarTargets) t.network};
    final entries = <NetworkEntry>[
      ...blockchain.networkEntries,
      for (final t in stellarTargets) StellarNetworkEntry(t.network),
    ];
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.cardDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: NetworkSelectorSheet(
          entries: entries,
          activeNetworkKey: blockchain.activeViewNetworkKey,
          onSelect: (entry) {
            if (entry is StellarNetworkEntry) {
              blockchain.setActiveStellarViewNetwork(entry.network);
              unawaited(
                blockchain.stellarSelection.select(
                  entry.network,
                  admitted: admittedStellar,
                ),
              );
            } else {
              blockchain.setActiveStellarViewNetwork(null);
              unawaited(blockchain.stellarSelection.clear());
              blockchain.setActiveNetworkKey(entry.networkKey);
            }
            Navigator.pop(ctx);
            if (mounted) setState(() {});
          },
          onAddCustomNetwork:
              blockchain.enabledFamilies.contains(ChainFamily.evm)
              ? () async {
                  Navigator.pop(ctx);
                  await Navigator.pushNamed(context, '/add-network');
                  if (mounted) setState(() {});
                }
              : null,
        ),
      ),
    );
  }

  Future<void> _handleAdminTrigger() async {
    final l = AppLocalizations.of(context);
    final secretController = TextEditingController();
    try {
      if (!mounted) return;
      final secret = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.cardDark,
          title: Text(
            l.adminControlCenter,
            style: GoogleFonts.outfit(color: Colors.white),
          ),
          content: TextField(
            controller: secretController,
            obscureText: true,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: l.adminSecretRequired,
              hintStyle: const TextStyle(color: Colors.white54),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, secretController.text),
              child: Text(l.continue_),
            ),
          ],
        ),
      );

      final trimmedSecret = secret?.trim() ?? '';
      if (trimmedSecret.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l.adminSecretRequired)));
        return;
      }

      if (!mounted) return;

      final blockchain = Provider.of<BlockchainService>(context, listen: false);
      final chainId = blockchain.activeChain.chainId;
      final walletAddress = await _walletService.getCurrentWalletAddress();
      if (walletAddress == null || walletAddress.isEmpty) {
        throw Exception(l.noActiveWalletFound);
      }

      final timestamp = DateTime.now().toUtc().toIso8601String();
      final message =
          'Owllet Admin Access\nWallet: $walletAddress\nChain: $chainId\nTimestamp: $timestamp';
      final signature = await _walletService.signMessageForAddress(
        walletAddress,
        message,
      );

      final verifyResponse = await http
          .post(
            AppEnvironment.blockchain('/$chainId/admin/verify'),
            headers: {
              'Content-Type': 'application/json',
              'X-Admin-Secret': trimmedSecret,
            },
            body: jsonEncode({
              'walletAddress': walletAddress,
              'message': message,
              'signature': '0x$signature',
            }),
          )
          .timeout(const Duration(seconds: 10));

      if (verifyResponse.statusCode != 200) {
        if (verifyResponse.statusCode == 401 ||
            verifyResponse.statusCode == 403) {
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(l.adminSecretRequired)));
          }
          return;
        }
        final errorMessage = AppErrorUtils.backendMessage(
          verifyResponse.body,
          fallback: l.networkError,
        );
        throw Exception(errorMessage);
      }

      debugPrint(
        'Admin access verified for wallet $walletAddress on chain $chainId',
      );
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) =>
              AdminDashboardScreen(adminSecret: trimmedSecret),
        ),
      );
    } catch (e, st) {
      debugPrint('Admin access failed: $e\n$st');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppErrorUtils.userMessage(e, fallback: l.networkError)),
        ),
      );
    } finally {
      secretController.dispose();
    }
  }

  Future<void> _confirmReset() async {
    final l = AppLocalizations.of(context);
    final authenticated = await SensitiveAccessGuard.verify(
      context,
      reason: 'Confirm to reset app data',
    );
    if (!authenticated || !mounted) {
      return;
    }

    final warn = await _walletService.stellarSafety.removalWarning();
    if (!mounted) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.cardDark,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          '${l.resetApp}?',
          style: GoogleFonts.outfit(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
        content: Text(
          warn
              ? '${l.confirmClearLocalData}\n\n${l.stellarRemoveWarning}'
              : l.confirmClearLocalData,
          style: GoogleFonts.outfit(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              l.cancel,
              style: GoogleFonts.outfit(color: Colors.white54),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              l.resetApp,
              style: GoogleFonts.outfit(color: AppColors.accentRed),
            ),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await _walletService.resetAppData();
    } catch (e) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.cardDark,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            l.resetApp,
            style: GoogleFonts.outfit(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
          content: Text(
            l.resetFailed,
            style: GoogleFonts.outfit(color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(
                l.continue_,
                style: GoogleFonts.outfit(color: AppColors.accentRed),
              ),
            ),
          ],
        ),
      );
      return;
    }
    if (!mounted) return;
    Navigator.pushNamedAndRemoveUntil(context, '/welcome', (route) => false);
  }

  Future<void> _openSeedPhraseBackup() async {
    final authenticated = await SensitiveAccessGuard.verify(
      context,
      reason: 'Authenticate to access seed phrase backup',
    );
    if (!authenticated || !mounted) {
      return;
    }
    await Navigator.pushNamed(context, '/backup-seed-phrase');
  }

  bool _shouldShowPatchStatus(AppPatchStatus status) {
    return switch (status) {
      AppPatchStatus.checking ||
      AppPatchStatus.outdated ||
      AppPatchStatus.downloading ||
      AppPatchStatus.restartRequired ||
      AppPatchStatus.failed => true,
      AppPatchStatus.idle ||
      AppPatchStatus.unavailable ||
      AppPatchStatus.upToDate => false,
    };
  }

  String _patchStatusText(AppPatchService patchService) {
    final nextPatch = patchService.nextPatchNumber;
    final patchSuffix = nextPatch == null ? '' : ' $nextPatch';
    return switch (patchService.snapshot.status) {
      AppPatchStatus.checking => 'Checking for updates',
      AppPatchStatus.outdated => 'Update available',
      AppPatchStatus.downloading => 'Downloading update$patchSuffix',
      AppPatchStatus.restartRequired =>
        'Update ready. Restart Owllet to apply.',
      AppPatchStatus.failed => 'Update check failed. We will retry later.',
      AppPatchStatus.idle ||
      AppPatchStatus.unavailable ||
      AppPatchStatus.upToDate => '',
    };
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final blockchain = Provider.of<BlockchainService>(context);
    final patchService = context.watch<AppPatchService>();
    final localeName =
        LanguageUtils.languageNamesByCode[Localizations.localeOf(
          context,
        ).languageCode] ??
        LanguageUtils.languageNamesByCode['en']!;

    return Scaffold(
      backgroundColor: AppColors.background,
      bottomNavigationBar: widget.showBottomNavigation
          ? const BottomNavBar(currentTab: null)
          : null,
      body: SafeArea(
        child: _loading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.accentRed),
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 26),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
                      child: SizedBox(
                        height: 44,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Center(
                              child: Text(
                                l.settings,
                                style: GoogleFonts.outfit(
                                  color: Colors.white,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (!widget.showBottomNavigation)
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: IconButton(
                                  key: const ValueKey('settings-back-button'),
                                  tooltip: MaterialLocalizations.of(
                                    context,
                                  ).backButtonTooltip,
                                  onPressed: _closeStandaloneSettings,
                                  constraints: const BoxConstraints(
                                    minWidth: 44,
                                    minHeight: 44,
                                  ),
                                  icon: const Icon(
                                    Icons.arrow_back_ios_new_rounded,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SettingsWalletHeaderCard(
                      walletName: _walletName,
                      walletAddress: _walletAddress,
                      onTap: () => Navigator.pushNamed(
                        context,
                        '/wallets',
                      ).then((_) => _load()),
                    ),
                    const SizedBox(height: 16),
                    SettingsSectionHeader(title: l.general),
                    SettingsGroupCard(
                      children: [
                        SettingsItemTile(
                          icon: Icons.wallet_outlined,
                          title: l.manageWallets,
                          onTap: () => Navigator.pushNamed(
                            context,
                            '/wallets',
                          ).then((_) => _load()),
                        ),
                        SettingsItemTile(
                          icon: Icons.hub_outlined,
                          title: l.switchNetwork,
                          trailing: _valueTrailing(
                            blockchain.activeViewNetworkName,
                          ),
                          onTap: _showNetworkSheet,
                        ),
                        SettingsItemTile(
                          icon: Icons.attach_money_rounded,
                          title: l.currency,
                          trailing: _valueTrailing(_currency),
                          onTap: _pickCurrency,
                        ),
                        SettingsItemTile(
                          icon: Icons.language_rounded,
                          title: l.chooseYourLanguage,
                          trailing: _valueTrailing(localeName),
                          onTap: () async {
                            final langController = context
                                .read<LanguageController>();
                            final languageCode = await Navigator.push<String>(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const LanguageSelectionScreen(),
                              ),
                            );
                            if (!mounted) return;
                            if (languageCode != null) {
                              await langController.setLanguageCode(
                                languageCode,
                              );
                              await _load();
                            }
                          },
                        ),
                      ],
                    ),
                    // Manage Networks: only shown for seed-phrase wallets.
                    // Private-key imports are EVM-only — no toggle needed.
                    if (_walletOrigin == WalletOrigin.derived) ...[
                      const SizedBox(height: 14),
                      SettingsSectionHeader(title: 'Manage Networks'),
                      SettingsGroupCard(
                        children: [
                          BitcoinNetworkPreferenceTile(
                            origin: _walletOrigin,
                            wallet: _walletService,
                          ),
                          StellarNetworkPreferenceTile(
                            origin: _walletOrigin,
                            wallet: _walletService,
                          ),
                          if (_supportedFamilies.contains(ChainFamily.evm))
                            SettingsItemTile(
                              icon: Icons.hexagon_outlined,
                              title: 'EVM Networks',
                              subtitle: 'Ethereum, BNB, Base & more',
                              onTap: () => _toggleFamily(ChainFamily.evm),
                              trailing: Switch(
                                value: _enabledFamilies.contains(
                                  ChainFamily.evm,
                                ),
                                onChanged: (_) =>
                                    _toggleFamily(ChainFamily.evm),
                                activeThumbColor:
                                    context.chainTheme.accentColor,
                                activeTrackColor: context.chainTheme.accentColor
                                    .withValues(alpha: 0.3),
                                inactiveThumbColor: Colors.white38,
                                inactiveTrackColor: Colors.white12,
                              ),
                            ),
                          if (_supportedFamilies.contains(ChainFamily.solana))
                            SettingsItemTile(
                              icon: Icons.blur_circular_rounded,
                              title: 'Solana',
                              subtitle: 'SOL and SPL tokens',
                              onTap: () => _toggleFamily(ChainFamily.solana),
                              trailing: Switch(
                                value: _enabledFamilies.contains(
                                  ChainFamily.solana,
                                ),
                                onChanged: (_) =>
                                    _toggleFamily(ChainFamily.solana),
                                activeThumbColor:
                                    context.chainTheme.accentColor,
                                activeTrackColor: context.chainTheme.accentColor
                                    .withValues(alpha: 0.3),
                                inactiveThumbColor: Colors.white38,
                                inactiveTrackColor: Colors.white12,
                              ),
                            ),
                          if (_supportedFamilies.contains(ChainFamily.tron))
                            SettingsItemTile(
                              icon: Icons.change_history_rounded,
                              title: 'Tron',
                              subtitle: 'TRX and TRC-20 tokens',
                              onTap: () => _toggleFamily(ChainFamily.tron),
                              trailing: Switch(
                                value: _enabledFamilies.contains(
                                  ChainFamily.tron,
                                ),
                                onChanged: (_) =>
                                    _toggleFamily(ChainFamily.tron),
                                activeThumbColor:
                                    context.chainTheme.accentColor,
                                activeTrackColor: context.chainTheme.accentColor
                                    .withValues(alpha: 0.3),
                                inactiveThumbColor: Colors.white38,
                                inactiveTrackColor: Colors.white12,
                              ),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 14),
                    SettingsSectionHeader(title: l.security),
                    SettingsGroupCard(
                      children: [
                        SettingsItemTile(
                          icon: Icons.lock_outline_rounded,
                          title: l.changePassword,
                          subtitle: l.passcodeUnlock,
                          onTap: () => Navigator.pushNamed(
                            context,
                            '/password-security',
                          ),
                        ),
                        SettingsItemTile(
                          icon: Icons.shield_outlined,
                          title: l.twoFactorAuth,
                          subtitle: 'Owllet Shield 2FA',
                          onTap: () =>
                              Navigator.pushNamed(context, '/two-factor-setup'),
                        ),
                        if (_walletOrigin == WalletOrigin.derived)
                          SettingsItemTile(
                            icon: Icons.vpn_key_rounded,
                            title: l.seedPhraseBackup,
                            subtitle: l.actionRequired,
                            attention: true,
                            onTap: _openSeedPhraseBackup,
                          ),
                      ],
                    ),

                    const SizedBox(height: 14),
                    SettingsSectionHeader(title: l.others),
                    SettingsGroupCard(
                      children: [
                        SettingsItemTile(
                          icon: Icons.privacy_tip_outlined,
                          title: l.privacyPolicy,
                          onTap: () =>
                              Navigator.pushNamed(context, '/privacy-policy'),
                        ),
                        SettingsItemTile(
                          icon: Icons.description_outlined,
                          title: l.termsOfService,
                          onTap: () => Navigator.pushNamed(
                            context,
                            '/terms-and-conditions',
                          ),
                        ),
                        SettingsItemTile(
                          icon: Icons.link_rounded,
                          title: 'Connected Apps',
                          subtitle: 'Manage dapp wallet access',
                          onTap: () =>
                              Navigator.pushNamed(context, '/connected-apps'),
                        ),
                        SettingsItemTile(
                          icon: Icons.chat_bubble_outline_rounded,
                          title: l.feedback,
                          onTap: () =>
                              Navigator.pushNamed(context, '/feedback'),
                        ),
                        SettingsItemTile(
                          icon: Icons.palette_outlined,
                          title: 'Wallet Theme',
                          trailing: _valueTrailing(() {
                            try {
                              return context.watch<ThemeController>().isClassic
                                  ? 'Classic'
                                  : 'Adaptive';
                            } catch (_) {
                              return 'Adaptive';
                            }
                          }()),
                          onTap: () => WalletThemeSelectorSheet.show(context),
                        ),
                        SettingsItemTile(
                          icon: Icons.people_alt_outlined,
                          title: l.referrals,
                          onTap: () =>
                              Navigator.pushNamed(context, '/referrals'),
                        ),
                        SettingsItemTile(
                          icon: Icons.groups_2_outlined,
                          title: l.joinOurCommunity,
                          onTap: () =>
                              Navigator.pushNamed(context, '/community'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    Center(
                      child: GestureDetector(
                        onTap: _handleAdminTrigger,
                        onLongPress: _handleAdminTrigger,
                        child: Column(
                          children: [
                            Text(
                              'Owllet v${patchService.supportVersionLabel}',
                              style: GoogleFonts.inter(
                                color: const Color(0xFF64748B),
                                fontSize: 14,
                                fontWeight: FontWeight.w400,
                              ),
                            ),

                            if (_shouldShowPatchStatus(
                              patchService.snapshot.status,
                            )) ...[
                              const SizedBox(height: 6),
                              Text(
                                _patchStatusText(patchService),
                                textAlign: TextAlign.center,
                                style: GoogleFonts.inter(
                                  color: const Color(0xFF64748B),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Center(
                      child: OutlinedButton.icon(
                        onPressed: _confirmReset,
                        icon: const Icon(
                          Icons.refresh_rounded,
                          color: Color(0xFFEF4444),
                          size: 16,
                        ),
                        label: Text(
                          l.resetApp,
                          style: GoogleFonts.inter(
                            color: const Color(0xFFEF4444),
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFEF4444),
                          side: BorderSide(
                            color: const Color(
                              0xFFEF4444,
                            ).withValues(alpha: 0.25),
                            width: 1,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9999),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
