# owllet-core 0.3.0 release candidate review

Reviewer: Kiro (independent validation). Date: 2026-12-26.
Reviewed: `owllet-core` `feat/stellar-core` commit `19fdba8` ("prepare owllet-core 0.3.0 Stellar candidate") and `docs/stellar-dependency-review.md`.
Result: not ready to tag. Task 4.22 and Checkpoint 5 stay open. Two items block the tag (R-1, R-2), and the branch must merge to `main` first (R-3). No tag, push or deployment was made.

## What the candidate changes

Version metadata only: `Cargo.toml` 0.2.1 to 0.3.0 and a new description, both lockfiles, the native consumer pin, `DEPENDENCY_LICENSES.json` version, `RELEASE.md` paths, a 0.3.0 `CHANGELOG.md` entry, and a new pre-pin section in `docs/stellar-dependency-review.md`. No source or dependency version changed since `e507bd9`. The tree is clean.

## Verification

| Check | Result |
| --- | --- |
| `--no-default-features --features stellar --all-targets` | Pass, 23 tests |
| `--no-default-features --features solana --all-targets` | Pass, 14 tests |
| `--no-default-features --features stellar,solana --all-targets` | Pass, 32 tests |
| `--no-default-features --features ed25519 --all-targets` | Pass, 5 tests |
| default features `--all-targets` | Pass, 44 tests |
| `build --features bitcoin,signing-session,vault,stellar` (app configuration) | Pass |
| `stellar,signing-session,vault` and `--all-features` | Pass on `e507bd9` (31 and 133 tests). `19fdba8` changes only version metadata, so these results carry over |
| License inventory regenerated in a scratch worktree (`package_internal_core.py --inventory-only`) | 414 entries, no content difference from the committed file |
| `cargo audit --no-fetch` (RustSec `bc59f0e1`, 2026-12-24), cargo-audit 0.22.2 | 5 vulnerabilities, 9 warnings, matching Codex's report |

All eight design build-matrix configurations are covered. Licenses: the Stellar additions are Apache-2.0 (`stellar-xdr`, `stellar-strkey`, `escape-bytes`, `crate-git-revision`) or MIT OR Apache-2.0 (`heapless`, `ethnum`). The only MPL-2.0 entries (`fastrlp` 0.3.1 and 0.4.0) are pre-existing EVM dependencies. No entry lacks a license.

## Release blockers

- **R-1 Corrupted changelog heading.** The 0.3.0 heading contains U+FFFD (bytes `ef bf bd`) instead of the em dash (`e2 80 94`) used by every other heading. It must be fixed before tagging, because the tagged changelog cannot be amended later.
- **R-2 serde_json 1.0.151 (three advisories).** RUSTSEC-2026-0650 is reachable in the core. `sign_typed_data` parses dApp-supplied EIP-712 JSON into ethers-core `TypedData`, whose `message` is `BTreeMap<String, serde_json::Value>`, with the `raw_value` feature enabled and no input size limit. A crafted payload can overflow the stack, which aborts the process and crashes the app. The fix is a lockfile-only update: `cargo update -p serde_json --precise 1.0.157` resolves offline with no other change. It also clears RUSTSEC-2026-0649 and 0659. Kiro recommends updating `serde`, `serde_core` and `serde_derive` from the yanked 1.0.229 to 1.0.230 in the same change; that also resolves offline with no other change. Rerun the matrix and the audit afterwards.
- **R-3 Tag location.** `RELEASE.md` requires the tag on `main` after the preparation merges and post-merge checks pass. The candidate is on `feat/stellar-core`.

## Advisory applicability

| Advisory | Package | Path in the core | Applies? | Recommendation |
| --- | --- | --- | --- | --- |
| RUSTSEC-2026-0650 stack overflow parsing `Value` | serde_json 1.0.151 | EIP-712 typed data from dApps; vault records are parsed into strict structs with size caps (1,024, 4,096 and 8,192 bytes) | Yes, crash (denial of service) | Update to 1.0.157 before the tag (R-2) |
| RUSTSEC-2026-0649 `RawValue` from `Map` skips validation | serde_json 1.0.151 | The core does not deserialize `RawValue` from a `Map`; dependencies were not audited for it | Unlikely | Same update |
| RUSTSEC-2026-0659 bool map keys, non-UTF-8 error | serde_json 1.0.151 | No `bool`-keyed maps in the core | No known path | Same update |
| RUSTSEC-2026-0387 constant-time issues | crypto-bigint 0.5.5 | `elliptic-curve` 0.13 through `k256` and Alloy: EVM transaction signing (`PrivateKeySigner`) and BIP-32 secp256k1 derivation. EVM message and typed-data signing, TRON and Bitcoin use libsecp256k1. Stellar and Solana do not use it | Possibly. The advisory names APIs from 0.6 and 0.7; its applicability to 0.5.x is not confirmed. A timing attack needs a local, co-resident observer on the phone | No semver-compatible fix (patched in 0.7.6 or later; needs `elliptic-curve` 0.14, `k256` 0.14 and a newer Alloy). Accept with a written rationale for 0.3.0 and track the upgrade separately. Option: route EVM transaction signing through libsecp256k1, as messages already are, in a separate reviewed change |
| RUSTSEC-2026-0620 AVX-512 scalar multiplication | curve25519-dalek 4.1.3 | `ed25519-dalek` 2.2.0 for Stellar and Solana | No. In 4.1.3 the AVX-512 backend needs a nightly compiler and an x86_64 CPU with `avx512ifma` and `avx512vl`. Core CI and release use stable; the app's release targets are ARM. The backend pins Rust 1.100.1 stable | Accept for 0.3.0 with that rationale. Keep release builds on stable and add no `-C target-cpu=native`. The fix needs curve25519-dalek 5.1.0, which needs a major `ed25519-dalek` upgrade |

Warnings (non-blocking, all pre-existing): unmaintained `bincode` 1.3.3, `chrono` 0.4.45, `derivative` 2.2.0 and `paste` 1.0.15; unsound `rustix` 1.1.5 (xattr with a zero-length buffer; reached only through `tempfile` from `ethers-core` on non-Windows targets, and the core does not call xattr); yanked `pin-project-lite` 0.2.17 and `serde`/`serde_core`/`serde_derive` 1.0.229.

## Other findings (non-blocking)

1. The core has no `cargo audit` step in CI and no audit configuration. Add an audit step with an `audit.toml` that lists each accepted advisory and its reason, so new advisories fail CI while the two accepted ones stay documented.
2. Add a "Known advisories" note to the 0.3.0 changelog entry naming the two accepted advisories, and mention the new `stellar-xdr` =30.0.0 and `stellar-strkey` =1.0.1 dependencies.
3. The dependency review says the package declares Rust 1.87.0, but `Cargo.toml` has no `rust-version`, and the locked graph declares minimums of 1.88 (`heapless`, Stellar plus vault) and 1.94.1 (Alloy, all features). Either remove the 1.87.0 statement or set `rust-version` to a tested value. CI and the app build on stable, so this does not block the tag.
4. The Android size figure is still the isolated codec delta (178.4 KiB). The linked library comparison belongs to the adapter pin (task 9.1), as the review states.

## Downstream lockfiles (outside this release)

- The Flutter adapter (`fomowl_wallet/rust/Cargo.lock`) and the backend (`backend/Cargo.lock`) both lock serde_json 1.0.149, crypto-bigint 0.5.5 and curve25519-dalek 4.1.3. Path and Git consumers resolve their own graphs, so updating the core lockfile does not fix them.
- Task 9.1 (adapter pin) should update serde_json to 1.0.157 or later in the adapter lockfile and rerun `cargo audit` there.
- The backend parses untrusted request bodies and third-party provider responses into `serde_json::Value`. Antigravity's `cargo audit` evidence for Checkpoint 8 will report the same advisories. Recommend the same serde_json update in a separately validated backend change.

## To close task 4.22

1. Fix the changelog heading (R-1).
2. Update serde_json to 1.0.157 and serde to 1.0.230 (R-2), and regenerate the inventory.
3. Record the crypto-bigint and curve25519-dalek acceptance in the dependency review and changelog.
4. Rerun the eight-configuration matrix, Clippy, the native consumer and `cargo audit`. Expect only the two accepted advisories.
5. Merge to `main`, pass the post-merge checks and create the annotated `v0.3.0` tag (R-3). Kiro then re-verifies the tagged commit before ticking task 4.22 and Checkpoint 5.
