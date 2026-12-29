# Stellar core review — tasks 4.19–4.21, app task 12.8 and 0.3.0 readiness

Reviewer: Kiro (independent validation). Date: 2026-12-26.
Reviewed: `owllet-core` `feat/stellar-core` commit `e507bd9` (Stellar vault, Property 8, negative-network fixtures, native consumer) and `fomowl_wallet` `feat/stellar-native` commit `d5c2e24` (app modularity checks).
Result: no blocking findings; tasks 4.19, 4.20, 4.21 and 12.8 marked complete. Task 4.22 (release 0.3.0) and Checkpoint 5 stay open.

## Verification (owllet-core)

| Check | Result |
| --- | --- |
| `cargo fmt --all -- --check` | Pass |
| `cargo clippy -D warnings`, `--all-features --all-targets` and `stellar,signing-session,vault` | Pass |
| `cargo test --locked --no-default-features --features stellar,signing-session,vault` | Pass, 31 tests |
| `--all-features --test stellar_properties property_8` | Pass, 256 cases |
| `--all-features --test stellar_negative` | Pass, 17 vectors |
| `cargo test --locked --all-features` (full suite) | Pass, 133 passed, 0 failed |
| `examples/native-consumer -- --self-test` | Pass, including `PASS Stellar: SEP-0005 identity, vault, memo, testnet signature and lock` |
| `module_size_report.py --base 9918187` | Pass; `stellar_vault.rs` 138, `vault_error.rs` 18 lines |

Fixture provenance: the 17 rows of `tests/fixtures/stellar/rejections.txt` were compared with `test/fixtures/stellar/acceptance/negative-network/rejections.json` (`@stellar/stellar-sdk` 17.5.0). All 17 match on case ID, expected core verdict, expected transaction hash and envelope bytes. The validity-window row uses close time 1798281419, which is `maxTime - 301`.

## Against the specification

- R3.1 (task 4.19): the record is versioned JSON with `deny_unknown_fields`; AES-256-GCM with AAD `owllet-wallet:v1:AES-256-GCM:stellar:{G}`, as task 4.19 specifies. Family, version and algorithm must match exactly.
- R3.2: `open_stellar_account_vault` decrypts straight into a new `StellarSigningSession` and returns only a weak handle. The plaintext buffer is `Zeroizing`.
- R3.4: after decryption the key's public key must equal the expected account, otherwise `AddressMismatch`. `authentic_record_with_the_wrong_key_material_cannot_open_or_export` covers an authentic record holding the wrong key.
- R3.5: malformed, oversized (over 1,024 bytes), uppercase-hex, other-family and rebound records fail closed. There is no fallback to mnemonic re-derivation.
- Property 8 (task 4.20): for random seeds, indexes, wrapping keys and nonces, seal then open succeeds for the bound address; another address gives `AddressMismatch`; a rebound address and a wrong key give `AuthenticationFailed`; a single-bit flip at any position fails. Flips that make the record invalid UTF-8 are skipped, because the API takes `&str`. Rejecting uppercase hex closes the one case-flip that would otherwise decode to the same bytes.
- R3.10 (core portion): `export_stellar_account_secret` is a separate function from signing and returns a `Zeroizing<String>` S-secret. `stellar-strkey` 1.0.1 (Apache-2.0) zeroizes `PrivateKey` on drop and formats through a zeroizing scratch buffer. The app must still gate the call with the existing export authentication (task 9.x).
- R26.9 (task 4.21): wrong-network signature, hash computed from envelope bytes, signature over the raw payload, wrong hint, altered trustline limit, extra operation, operation source override, V0 and fee-bump envelopes, trailing bytes, ledger-bounds, min-sequence and extra-signers preconditions, missing `maxTime`, muxed transaction source and a 301-second window are each rejected with the expected typed verdict.
- Verifier change: the operation count is now checked before source, fee and memo, so an extra operation reports `OperationCount` instead of `Fee`. All Property 23 mutations still pass.
- Notes 3 and 4 of the 4.13–4.18 review are resolved: a duplicated valid signature is rejected with `Signature`, and revoked, locked and cross-session handles are asserted to fail with `StellarSigningError::Session`.

## App task 12.8 (`d5c2e24`)

- `dart run tools/module_size_report.dart --base 889a0a69` passes (1 new production module) and `stellar_import_boundary_check.dart` passes (no Stellar presentation files yet).
- Kiro checked both tools in a scratch worktree with planted violations. The boundary check rejected `package:http`, a relative import of `services/storage_service.dart`, `package:fomowl_wallet/src/rust/...` and a conditional `dart:io` import, and allowed a view-model import. The size report flagged a new 301-line file and `stellar_utils.dart`, and skipped `*.g.dart` and `*_tests.rs`. The scratch worktree was removed.
- Non-blocking: the size report reads `git diff --diff-filter=A`, so untracked local files are not checked until they are staged. CI checks committed files, so this only affects local runs. The CI fallback to the empty tree, used only when `merge-base` fails, would count every pre-existing file as new.

## Notes (non-blocking)

1. The host supplies the 12-byte nonce. The adapter (task 9.x) must use a fresh CSPRNG nonce for every seal, because the same wrapping key also seals other families.
2. `open_stellar_account_vault` returns one session per account. That matches the single-signer session, but the adapter must revoke every open Stellar session on lock, wallet switch, removal, logout and reset (R3.6).
3. The negative-fixture test checks the core verifier only. The gateway half of the same 17 vectors stays with the backend tasks.

## owllet-core 0.3.0 readiness (task 4.22)

Ready on code and tests: every Stellar core task except 4.22 is verified, and the full all-features suite, including every core property test and the SDK fixtures, passes.

Still required before tagging (Codex, task 4.22):

- `Cargo.toml` is still `0.2.1`; `CHANGELOG.md` has only a "planned, unreleased" 0.3.0 entry; the native consumer still pins `0.2.1`.
- Regenerate `DEPENDENCY_LICENSES.json` with `python scripts/package_internal_core.py --inventory-only`. The current file already lists `stellar-xdr`, `stellar-strkey` and `heapless`; confirm regeneration produces no diff.
- Run the full design build matrix. CI `ci.yml` already includes `ed25519`, `stellar`, `stellar,solana`, `stellar,signing-session,vault`, `solana`, default, the app configuration and `--all-features`. Kiro ran only the custody and all-features configurations locally because of memory limits.
- Design pre-pin checks: `cargo tree -e features` and license review, the Android release library size comparison, and the minimum-toolchain check against the app CI toolchain.
- Clean tree, then an annotated tag. No tag was created in this review.

Outside the core release, still open: the R2.4 MetaMask live capture, and the live gates B19, B22 live relay, B24, B7, B8 and B9.
