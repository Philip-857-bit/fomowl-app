# Modularity plan

Status: proposed. Owner: TBD. Based on a structural review of `lib/` (433 hand-written
Dart files, about 130,000 lines) and a comparison with MetaMask Mobile.

## Principles

- This is a production wallet. Every step must preserve behavior and ship on its own.
- No change to signing, sending or fee code without tests that cover the current behavior.
- Do not split files only to reach a line count.

## Current findings

### Oversized files (over 1,500 lines, all hand-written)

| File | Lines |
|---|---|
| `features/mini_apps/mini_app_host_screen.dart` | 5,213 |
| `screens/swap/swap_screen.dart` | 4,546 |
| `screens/swap/widgets/bridge_tab_content.dart` | 4,421 |
| `services/blockchain_service.dart` | 3,873 |
| `screens/transaction/transaction_processing_screen.dart` | 2,262 |
| `features/discover/provider/dapp_provider_bridge.dart` | 2,224 |
| `screens/home/home_screen.dart` | 2,210 |
| `services/wallet_service.dart` | 2,062 |

Also over 1,000 lines: `transfer_confirmation_screen.dart` (1,152) and `send_token_screen.dart` (1,312).

### Structure

- 65 screen files import `services/` directly. Some screens and features call HTTP or storage directly.
- Six service or repository files live under `screens/`: `admin/admin_api_service`,
  `home/home_banner_service`, `home/home_banner_snapshot_service`,
  `home/home_portfolio_api_service`, `home/home_portfolio_repository`,
  `home/home_portfolio_snapshot_service`.
- `services/` has 72 flat files next to four subfolders. Swap and bridge code is spread
  over about ten files in `services/` and `services/blockchain/`.
- `wallet_service` and `blockchain_service` contain the logic for all chain families.
- Bitcoin (`services/bitcoin/`, 34 files) is already modular and is the model to follow.

### Comparison with MetaMask Mobile

| | MetaMask Mobile | This app |
|---|---|---|
| Source files over 30 KB | 1.3% | 6.5% |
| Source files over 50 KB | 0.47% | 1.8% |
| Source files over 100 KB | 0.12% | 0.9% |
| Test files per source file | 0.66 | 0.51 |

MetaMask separates controllers (`core/`), a shared component library, and per-chain
modules (`multichain-*`). It also has a `CODEOWNERS` file. Its largest files are partly
generated or embedded assets, plus a few feature controllers.

## Plan

### Phase 0: guardrails (no behavior change)

- [x] File size budget in CI: `scripts/check_file_sizes.py`, baseline in
      `scripts/file_size_baseline.json`. New files must stay at or below 1,500 lines.
      Baselined files must not grow. Lower the baseline with `--update` after a split.
- [ ] `CODEOWNERS` with named owners for `lib/services/`, `lib/services/bitcoin/`,
      `lib/screens/wallet/` and `lib/screens/swap/`. Needs GitHub handles.
- [ ] Characterization tests for the money paths: transfer (EVM, Solana, TRON), swap,
      bridge, and signing. These are the gate for Phases 3 and 4.

### Phase 1: file moves only

- [x] Move the six service files out of `screens/` into `services/`. Done: `services/admin/`
      and `services/home/`. Their data and calculator files moved to `models/home/` so the
      services do not import from `screens/`. Verified: `flutter analyze` clean, 48/48
      related tests pass before and after.
- [ ] Group flat `services/` files into folders: `swap/`, `bridge/`, `storage/`,
      `notifications/`, `history/`. Change imports only.
- [ ] Verify with `flutter analyze` and `flutter test`. One PR per folder.

### Phase 2: extract pure logic

- [ ] Transfer arguments and network resolution (`TransferArgs`) from
      `transfer_confirmation_screen`: network key, family, network name, native symbol,
      decimals, native-token check.
- [ ] Explorer URL builder as a shared utility. Removes the duplicated Bitcoin URL.
- [ ] Display-string builders (amount subtitle, total, fee labels) as testable functions.
- [ ] Repeat for `send_token_screen` and `home_screen`.

### Phase 3: split screens by flow

- [ ] Give each large screen a controller (`ChangeNotifier`) for its state and logic.
- [ ] Break the widget tree into section widgets in a `widgets/` subfolder.
- [ ] Order: `swap_screen`, `bridge_tab_content`, `transfer_confirmation_screen`,
      `home_screen`, `mini_app_host_screen`, `transaction_processing_screen`.
- [ ] Move Bitcoin sign and broadcast out of `transfer_confirmation_screen`.

### Phase 4: split core services (highest risk, last)

- [ ] `wallet_service`: per-chain signer and sender behind one interface
      (EVM, Solana, TRON). The service becomes a coordinator.
- [ ] `blockchain_service`: split balances, prices, network selection, refresh coordination.
- [ ] `storage_service`: split by domain.
- [ ] One change per release. Do not start before Phase 0 tests cover the affected paths.

### Phase 5: shared UI and enforcement

- [ ] Grow `widgets/` into a shared component set (headers, close buttons, cards) and
      replace inline copies.
- [ ] Add lint or import rules so that `services/` and `models/` cannot import
      `screens/`, and screens do not call HTTP or storage directly.
- [ ] Lower the file size limit once most baselined files are split.

## Open items

- Confirm whether `screens/admin/` (about 2,000 lines) should ship in the production app,
  and how it is gated.
- Verify which `networkKey` `sendTronTransaction` should receive in
  `transfer_confirmation_screen`. It currently gets `blockchain.activeNetworkKey` while
  the rest of the flow uses the transfer's own network key.
- Check the balance pre-check in `transfer_confirmation_screen`: it converts a `double`
  balance to base units, and the Solana path skips the check when the balance is unknown.
