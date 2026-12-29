# Stellar checklist reconciliation against cloud CI (2026-12-29)

Reviewer: Kiro (independent validation).

## CI evidence (GitHub Actions, branch `ci/cloud-owllet-20261229`)

| Repository | Commit | Run | Result |
| --- | --- | --- | --- |
| `fomowl_wallet` | `30b3214` (includes `6934a14`, `9cafdf1`, `a9a21f6` and the discovery work) | 52504297091 Dart Analysis and Tests | Success: analyze, full test suite, module size (46 new modules) and import boundary checks; all 16 discovery tests pass |
| backend | `cb963f7` (includes gateway `1b71736` and modernization) | 52504570854 Rust | fmt, clippy, build, full `cargo test --locked`, filtered `stellar`/`merchant`/`centiiv`/`bitcoin`/`palmpay`/`db::` guards, contract freeze, module size, container, prod-build and PostgreSQL KYB jobs succeed. **audit fails** (RUSTSEC-2026-0387 `crypto-bigint 0.5.5`) |
| `owllet-core` | `d003b07` | 52504260689 SDK compatibility | native (Windows, Ubuntu) and capabilities succeed. **audit fails** (same advisory) |

Backend Stellar evidence in the build log: 44 Stellar tests pass, 0 fail. Properties 3, 27, 28, 29, 34, 35, 38, 40, 41, 42, 44, 45, 46, 47 and 48 (`property_44_and_48_complete_account_and_history_independence`) pass. The 3 acceptance-fixture tests and the multi-operation history tests pass, so H-1 (operation index) is resolved. The frozen `openapi.yaml` blob is still `08e8df14b3a416e22ca379c1b192e7a1ef0a9ef0`.

## Tasks marked complete

- Section 6: 6.1–6.22 (section 6 complete).
- Section 7: 7.1–7.10 and 7.12.
- 9.11 and 9.12: the discovery work is committed in `30b3214`, including the collision fix, and passes in CI.

## Kept open

- **7.11 Gateway integration tests:** the integration tests pass, but the task's verify step includes `cargo audit`, which fails. Checkpoint 8 stays open for the same reason and for the live gates.
- **4.22 / Checkpoint 5:** `v0.3.0` is not tagged; the core audit fails; the modernized core (`2f468c9`) is not merged to `main`.
- **Security gate:** RUSTSEC-2026-0387 in core, adapter and backend lockfiles needs removal or an approved, time-limited exception.
- **Live gates:** 14.1–14.4 (B19, B22, B24), 14.7 signing review, 14.8 testnet evidence, 14.9 mainnet readiness, B7 issuer sign-off, R2.4 MetaMask capture.
- **Device gate:** 11.13 journal durability on Android and iOS.

## Remaining mandatory implementation tasks

9.1, 9.2, 9.7, 11.1, 11.2, 11.10, 11.11, 11.12, 12.1, 12.3, 12.4, 12.5, 12.6, 12.7. The Flutter branch has no `rust/src/api/stellar_*.rs` bridge modules or crypto facade yet, so 9.1 and 9.2 are open.
