# Stellar Flutter foundation review — tasks 9.3–9.6, 9.9, 9.10

Reviewer: Kiro (independent validation). Date: 2026-12-28.
Reviewed: `fomowl_wallet` `feat/stellar-native` commits `8777067` (tasks 9.3–9.5), `1221333` (task 9.6) and `836e15e` (tasks 9.9–9.10).
Result: tasks 9.4, 9.5 and 9.10 marked complete. Tasks 9.3, 9.6 and 9.9 stay open: 9.3 for full-suite evidence, 9.6 and 9.9 for one blocking finding each (S-1, S-2).

## Verification

| Check | Result |
| --- | --- |
| `flutter test --concurrency=1` on `test/stellar/models`, `test/stellar/account`, `chain_model_test`, `bitcoin_chain_model_test`, `storage_service_test`, `bitcoin_seed_wallet_initializer_test`, `services/wallet_vault_service_test`, `send_fiat_input_test` | Pass, 65 tests |
| `flutter analyze` on all 39 Dart files changed by the three commits | No issues |
| `dart run tools/module_size_report.dart --base 1391e9d` | Pass, 15 new modules, none over 300 lines (largest `stellar_account_store.dart` 266) |
| `dart run tools/stellar_import_boundary_check.dart` | Pass (no Stellar screens yet) |
| Full app `test/` suite (task 9.3 verify command) | Not run, to avoid a full Flutter build while Codex is working |

Independent fixtures: the codec test reads every `familyDecoding` row of `test/fixtures/stellar/acceptance/compatibility/storage-and-policy.json`, and the policy test uses its `stale_policy_with_admission_record` lifecycle row. Both pass.

## Family codec and legacy compatibility (9.3, 9.4)

- `ChainFamilyCodec.tryFromWireValue` matches the design: null, empty and all-digit tokens are EVM; the five names decode; anything else is `null`. `fromWireValue` and `NetworkKey.familyOf` now throw instead of defaulting to EVM (R1.6, R1.7, R1.11).
- `NetworkKey.tryFamilyOf` accepts only `stellar:pubnet` and `stellar:testnet`, so the merchant key `stellar:mainnet` is rejected (R1.12). `eip155:{id}` stays EVM.
- Stored family lists, custom chains, wallet-token payloads and custom-token lists filter with `tryFromWireValue`/`isLegacyEntry` before decoding, so unknown or Stellar entries are dropped instead of becoming EVM.
- Downgrade safety (R4.8, R22.10): `addressesByFamily` never stores Stellar or unknown families; `setEnabledChainFamilies` never writes `stellar`; `setActiveNetworkKey` ignores Stellar and unknown keys; the Stellar view selection uses its own `stellar_active_network_v1` key and only returns admitted networks. An older build therefore never reads a Stellar value from a legacy key.
- Property 4 (9.4): 256 random cases plus the fixture rows pass.
- **Note N-1 (non-blocking).** `_handleWalletTransferRequest` in `mini_app_host_screen.dart` calls `NetworkKey.familyOf` on the mini-app's `networkKey` without first checking `availableNetworkEntryForKey`, as the balance handler does. An unknown family now throws `FormatException` out of the bridge callback instead of returning `{ok:false}`. It is rejected, which satisfies R1.7, but the mini-app receives no structured error. Add the same availability check.

## Value types (9.5)

Amounts, reserves and fees are `BigInt` parsed from digit strings with i64/u64 range checks, never `double` (R7.4). `ActiveStellarAccount` requires exactly one native balance and a trustline for every issued asset. Unknown, absent and active accounts are separate types, so an unknown account cannot be shown as unused (R19.23).

## Stores (9.6)

Verified:
- Layout matches the design: manifest and vault records in secure storage, public address plus per-network Policy_Admission_Records in SharedPreferences. Public metadata never contains the wrapping key.
- Interrupted writes: the slot is reserved as `pending` before the vault write. Interruption at each of the three writes recovers without replacing saved ciphertext. A committed slot with a missing vault fails closed instead of re-deriving (R3.5).
- Corrupt or mismatched vault records fail closed on read and on create, and are never overwritten (R4.4). Readback mismatches fail.
- Removal deletes custody, public metadata, both journal keys for both networks and the manifest, only for that wallet. A `removed` marker makes an interrupted removal resumable and blocks re-creation. Removal and reset revoke the generation, so stale work cannot revive data (R3.6, R4.9).
- Offline display reads only SharedPreferences and requires the matching network admission (R2.7, R4.11).

**S-1 (blocking): a corrupt manifest blocks wallet removal.**
- `deleteWallet` parses the manifest first. If it is malformed, `_manifest` throws `FormatException` before anything is deleted.
- `StorageService.removeWalletAccount` awaits `stellarAccounts.deleteWallet` before removing the account, so the whole wallet removal fails, including EVM and Bitcoin data.
- The only remedy is a full app reset. R4.9 requires removal to delete Stellar custody.
- Fix: on an unreadable manifest, still delete the public record, the vault at the wallet's derivation index (the public store binds one index per identity) and the journal keys, then delete the manifest. Add a test with a corrupt manifest during removal.

Notes (non-blocking):
- `checkStellarSlot` checks only the `G[A-Z2-7]{55}` shape. As the code comment says, native StrKey checks (task 9.2) must run before admission.
- A corrupt public record makes `admit` throw for that wallet until removal. Provisioning (9.7) should surface this as the wallet's retry state (R4.10).
- `clearAll` now throws if `SharedPreferences.clear()` returns false. That is a reasonable fail-closed change to reset behavior; mention it in the PR.

## Rollout policy and admission (9.9, 9.10)

Verified:
- `RuntimePolicySnapshot` parses the three fields from `policy.features`, matching the backend's runtime config. The fields default to false. Enabled flags require literal `true`; any present non-`false` shutdown value counts as shutdown (fail closed) (R22.1).
- Pure rule `admits = stellarEnabled && !shutdown && visible && policy age <= 24 h && capability available, same network, age <= 5 min` (R22.2). The 24 h matches the contract's `freshness.md` rollout-policy limit.
- Production testnet restriction (R1.5): testnet is visible only when `stellarTestnetEnabled` and the build audience is not production. `BITCOIN_BUILD_AUDIENCE` defaults to `production`, so a build without the define never shows testnet.
- Freshness (R22.4): the Stellar policy carries its own `checkedAt`. A persisted policy hydrated after the 1 h global TTL is still kept for Stellar with its original time, so a stale policy blocks transactions and still allows address display.
- Emergency shutdown and recovery (R22.11, R22.12): shutdown blocks probes and reconciliation. Any policy change discards in-flight probe and reconciliation results. After shutdown ends, `canTransact` stays false until a new reconciliation completes. A fresh session starts unreconciled.
- Imported wallets never probe or display (R4.7). Disabled Stellar still allows read-only reconciliation (R22.6). Maintenance blocks transactions but not reconciliation, matching `maintenance.md`.
- Property 36 (9.10): all 512 flag and audience combinations plus 256 random freshness samples match the rule.

**S-2 (blocking for 9.9): address display is not hidden while Stellar is disabled or shut down.**
- `offlineAccount` returns the stored address whenever the network is visible. It does not check `stellarEnabled` or `stellarEmergencyShutdown`.
- R22.6 requires hiding receive actions while Stellar is disabled. R22.11 requires hiding Stellar actions during shutdown. The fixtures `disabled_after_use` and `emergency_shutdown_then_resume` both expect `actions: hidden`.
- Stale policy (R22.4) and offline launch with a record (R2.7) must still show the address. So the rule should hide display only when a policy, live or cached, explicitly has `stellarEnabled=false` or shutdown active, and keep it when the policy is merely stale or the app is offline.
- Put this decision in the admission service, where the pure rule lives, rather than in each screen. Add tests for both fixtures.

Notes (non-blocking):
- The Policy_Admission_Record field `policyStage` reads like the staged rollout that R22.8 excludes. If it records the build audience, rename it (for example `buildAudience`) before the format is persisted on devices.
- `canReconcile` does not check policy freshness. That is acceptable because the gateway enforces shutdown, but record it in the design.
- Any policy change, including unrelated fields, discards Stellar reconciliation and capability results. That is conservative and correct; it can cause extra reconciliation calls after routine policy edits.

## Modularity

All new files are under 300 lines. Edits to large existing files are dispatch or delegation:
- `blockchain_service.dart`: net −21 lines; the native-token builder moved to `blockchain/legacy_native_token.dart`.
- `storage_service.dart`: +16 lines.
- `runtime_config_service.dart`: +32 lines.
- `mini_app_host_screen.dart`: switch arms only.

This complies with R25.11 to R25.14. No catch-all file names.

## Frozen contract

Unchanged. The `openapi.yaml` blob is still `08e8df14b3a416e22ca379c1b192e7a1ef0a9ef0`; no contract file was touched.
