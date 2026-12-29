# Stellar Flutter review — fix commit aff2e6b and uncommitted tasks 9.11–9.12

Reviewer: Kiro (independent validation). Date: 2026-12-28.
Reviewed: `fomowl_wallet` `feat/stellar-native` commit `aff2e6b` (fixes for S-1, S-2 and N-1 from `flutter-review-9.3-9.10.md`) and the uncommitted working-tree implementation of tasks 9.11 and 9.12.
Result:
- Tasks 9.3, 9.6 and 9.9 are now marked complete.
- Tasks 9.11 and 9.12 pass review but stay open until they are committed. Uncommitted code can still change, and the working tree mixes them with unrelated edits.

## Full-suite evidence for task 9.3

`%TEMP%\owllet-stellar-full-final.log` ran from 17:49 to 18:00 on 2026-12-28 and ends `+1667 ~1: All tests passed!`.

It contains only the `test/stellar/models` Stellar tests, and commit `8777067` was made at 18:00:17. So it is valid full-suite evidence for task 9.3 (commit `8777067`). It does not cover `1221333`, `836e15e`, `aff2e6b` or the discovery work. Those are covered by the focused runs below.

## Verification

| Check | Result |
| --- | --- |
| `flutter test --concurrency=1` on `test/stellar`, `test/discovery`, `bitcoin_seed_discovery_test`, `discover_network_access_test`, `seed_account_activity_service_test`, `storage_service_test` and the six existing tests that call removal, account creation, import or the mini-app host | 129 passed, 1 failed. The failure is `test/stellar/network/contract_test.dart` (null check at line 37), new uncommitted task 9.13 work that Codex added during this review. Every in-scope test passed |
| In-scope counts | `stellar/account` 14 (incl. 1 new S-1 test, extended S-2 test), `stellar/models` 9, `discovery/cross_chain_regression_test` 14, `discovery/save_guard_property_test` 3, `bitcoin_seed_discovery_test` 9, `discover_network_access_test` 19, `seed_account_activity_service_test` 6, `storage_service_test` 7 |
| `flutter analyze` on every modified and untracked Dart file | 7 infos, all `curly_braces_in_flow_control_structures` in the in-progress `lib/services/stellar/network/stellar_http_transport.dart`. None in the files under review |
| `dart run tools/module_size_report.dart --base 1391e9d` | Pass, 24 new modules, none over 300 lines (`seed_account_scan.dart` 223) |

## S-1, S-2 and N-1 (commit aff2e6b)

- **S-1 fixed.**
  - `deleteWallet(wallet, knownIndex:)`: when the manifest is malformed and the caller supplies the wallet's derivation index, removal treats the manifest as removed. It then deletes the public record, the vault at that index, both journal keys for both networks and the manifest.
  - Secure-storage I/O errors still propagate.
  - `removeWalletAccount` passes `derivationIndex`.
  - New test `corrupt manifest does not prevent scoped wallet removal`: the wallet is removed, the other wallet's vault survives and the public record is gone.
  - Residual (non-blocking): a wallet with no derivation index, which means an imported wallet, still cannot be removed past a malformed Stellar manifest. Imported wallets never receive Stellar (R4.7), so this needs injected garbage.
- **S-2 fixed.**
  - `offlineAccount` returns the address only when the policy is absent (offline launch, R2.7), or when it has `stellarEnabled` and no shutdown.
  - A stale but enabled policy still shows it (R22.4).
  - The test now checks that a disabled policy and a shutdown policy hide the address, and that re-enabling shows it again (R22.6, R22.11).
- **N-1 fixed.**
  - The mini-app transfer handler now takes the family from `availableNetworkEntryForKey(networkKey)`.
  - An unknown or unavailable network returns `{ok:false, error:'Invalid settlement route.'}` instead of throwing.
  - No regression test was added. Recommend one with an unknown family and with `stellar:pubnet`.

## Tasks 9.11 and 9.12 (uncommitted)

Files reviewed:
- new: `lib/services/discovery/discovery_exclusion_store.dart` (60), `discovery_save_guard.dart` (69), `seed_account_scan.dart` (223, `part of` `wallet_service.dart`), `test/discovery/cross_chain_regression_test.dart`, `test/discovery/save_guard_property_test.dart`;
- modified: `storage_service.dart` (+120) and `wallet_service.dart` (+79 net).

Against the requirements:
- R18.24: removal adds the index to `discovery_exclusions_{group}` inside `StorageService.withWalletLock`, before `_saveWalletAccounts`.
- R18.25, R18.26: exclusions are a separate SharedPreferences key that survives checkpoint deletion and restarts. The scan skips excluded indexes and never probes them; the fixture tests assert index 1 is never queried. The save guard re-reads the set under the lock, so a removal finishing during a probe wins (`a removal completed during a network probe wins over a late positive`).
- R18.27, R18.35: excluded and saved indexes reset the unused run instead of counting toward the gap.
- R18.28: `createAdditionalWallet(restoreIndex:)` is accepted only for an excluded index and removes the exclusion after saving. Manual creation skips excluded gaps.
- R18.29: removing the last account of a group deletes its exclusions, checkpoint, `stellar_discovery_v1_{group}` and `discovery_gaps_{group}`. Reset clears everything under the lock.
- R18.30: re-import opens the first non-excluded account and keeps the set (test `completed scan, restart, re-import and manual restore preserve user intent`).
- R18.31, Property 39 (9.12): the guard re-reads, under the lock, vault lock state and generation, run identifier, group existence, address identity and exclusions. The pure `decide` function is checked over all 64 combinations: save only for mask 39, resume only for 23 and 55. The interleaving test covers run supersession, a concurrent exclusion, lock/unlock generation and address mismatch. Corrupt exclusion data fails closed.
- R18.32: provider calls happen outside the lock. Only local saves, vault checks and provisioning run inside it.
- R18.33: a failed check keeps the checkpoint at the first unchecked index while later positives are still saved (`pending at five breaks the gap and preserves a funded seven`).
- R18.34: a saved account found again resumes `_initializeDerivedWallet` instead of being skipped.
- R26.19: all 8 rows of Kiro's `discovery/cross-chain-regression.json` pass. For EVM, Solana, TRON and Bitcoin, a removed index is not restored and never-removed results are unchanged: indexes `[0, 1]`, last index checked 6. The fixture field `stellarRequestsMade` is not asserted yet; that belongs to the Stellar catch-up scan.
- `withWalletLock` is a correct FIFO, non-reentrant chain. No locked entry point is called from inside another locked section in the current code.

Findings (non-blocking, address before or with the commit):
1. **Forward risk for task 9.7.**
   - `resume` and `save` run `_initializeDerivedWallet` inside the wallet lock.
   - Today it does only local work: vault verification for every account, and Bitcoin provisioning from local data.
   - Once Stellar provisioning is added there, its capability probe is a network request and would break R18.32. Stellar provisioning must run after the guard returns, outside the lock.
2. **Stuck scan on an address collision.** If the derived address at an index already exists as another wallet (for example the same key imported separately), the guard returns `stop` on every run. The checkpoint is never cleared, and discovery shows `paused` indefinitely. Treat this as "already present", skip the index and continue.
3. **Corrupt exclusion set blocks removal.**
   - `discoveryExclusions.add` throws `FormatException`, so `removeWalletAccount` fails for every account in that group.
   - Failing closed protects R18.26, but the user needs a visible error and a recovery path, for example a full reset or a support action.
4. **Behavior change outside Stellar.**
   - `importWalletsFromMnemonic` now saves one account and finds the rest in the background, with a status notifier.
   - Before, it scanned synchronously and returned all accounts with `discoveryPartial`.
   - This changes import UX on every chain, and touches `import_secret_phrase_screen.dart`, `app_shell_screen.dart`, `wallets_screen.dart` and `unlock_screen.dart`. List it in the PR description for product-owner review.
5. **Design update.** The new SharedPreferences keys `discovery_gaps_{group}` and `pending_seed_discovery` are not in the design's storage table. Older builds ignore them; add them for completeness.
6. **Commit hygiene.** The working tree also has unrelated modified files: eight-language `.arb` and generated localization files, and `seed_account_activity_service.dart` and its test, which predate this task. It also has new task 9.13 network files. Commit 9.11 and 9.12 separately so each review maps to one commit.

## Frozen contract

Unchanged. The `openapi.yaml` blob is still `08e8df14b3a416e22ca379c1b192e7a1ef0a9ef0`.
