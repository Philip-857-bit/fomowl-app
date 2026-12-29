# owllet-core 0.3.0 dependency remediation review

Reviewer: Kiro (independent validation). Date: 2026-12-27.
Reviewed: `owllet-core` `feat/stellar-core` commit `4a56e1e`, `fomowl_wallet` `feat/stellar-native` commit `1391e9d` (with `69ba48d`), and backend `feat/stellar-gateway` commit `7b0c279` in the new worktree `backend-stellar`.
Result: blockers R-1 (changelog) and R-2 (serde_json) from `core-review-0.3.0-rc.md` are fixed. Task 4.22 and Checkpoint 5 stay open. Two blockers remain: the audit policy for the two unfixed advisories (P-1) and the merge to `main` (R-3).

## Dependency updates

| Lockfile | serde_json | serde family | Audit (RustSec `bc59f0e1`, cargo-audit 0.22.2, offline) |
| --- | --- | --- | --- |
| core `Cargo.lock` | 1.0.151 to 1.0.157 | 1.0.229 (yanked) to 1.0.230 | 2 vulnerabilities: RUSTSEC-2026-0387, RUSTSEC-2026-0620 |
| `examples/native-consumer/Cargo.lock` | 1.0.151 to 1.0.157 | 1.0.229 to 1.0.230 | Same 2 |
| `fomowl_wallet/rust/Cargo.lock` | 1.0.149 to 1.0.157 | 1.0.228 (unchanged, not yanked) | Same 2 |
| `backend-stellar/Cargo.lock` | 1.0.149 to 1.0.157 | 1.0.228 (unchanged) | 19, see "Backend" below |

- Each changed lock checksum equals the SHA-256 of the cached registry `.crate` (serde_json 1.0.157 `debc07d7…`, serde 1.0.230 `8437a8b4…`, serde_core `10d1b8f4…`, serde_derive `b0ae7ca7…`).
- No other package changed in any lockfile. The serde_json advisories RUSTSEC-2026-0649, 0650 and 0659 no longer appear in any of the four audits.
- `DEPENDENCY_LICENSES.json` changes only the four version strings. License identifiers are unchanged.
- Backend frozen contract: no change under `docs/contracts` since `3cae3be`; `openapi.yaml` blob still `08e8df14b3a416e22ca379c1b192e7a1ef0a9ef0`. The `backend-stellar` tree is clean. The older `backend` worktree is now on `develop`.

## Changelog

The 0.3.0 heading now uses U+2014 (`e2 80 94`) like every other heading; the file has no U+FFFD. The entry records the serde updates and states that the crypto-bigint and curve25519-dalek findings remain open. Before the tag, the entry must state the final decision for those two (see P-1).

## CI audit gates

- `ci.yml` adds an `audit` job: cargo-audit 0.22.2 installed with `--locked`, auditing both SDK lockfiles and failing if either fails.
- `release.yml` audits both lockfiles again after validation and before packaging.
- The gates are correct and fail closed. There is no `audit.toml` and no `--ignore`, so both advisories still fail the audit.
- Consequence: the `audit` job fails on every push today. A `v0.3.0` tag would start the release workflow, which would stop at the audit step and produce no artifact. The policy question must be settled before tagging.
- Non-blocking: the CI job downloads the live advisory database, so a new advisory can fail CI or a release at any time. That is intended; record it in `RELEASE.md`.
- `69ba48d` addresses Kiro's earlier note: the app size report now also checks untracked new modules.

## Remaining release blockers

- **P-1 Audit policy for two advisories with no compatible fix.**
  - RUSTSEC-2026-0387 (crypto-bigint 0.5.5) needs 0.7.6 or later, which means `elliptic-curve` 0.14, `k256` 0.14 and a newer Alloy and `ethers-core` stack.
  - RUSTSEC-2026-0620 (curve25519-dalek 4.1.3) needs 5.1.0, which needs a major `ed25519-dalek` upgrade shared with `solana-keypair`.
  - Neither is a lockfile-only change, and neither can land safely in 0.3.0.
- **R-3 Merge and tag location.** `RELEASE.md` requires the tag on `main` after the preparation merges and post-merge checks pass.

## Recommended remediation strategy

1. **Record time-bounded exceptions, not silent suppression.** Add `.cargo/audit.toml` with `[advisories] ignore` listing only RUSTSEC-2026-0387 and RUSTSEC-2026-0620. Both CI and the release workflow read it. Each entry should have a comment with the rationale, an owner, a review link to `docs/stellar-dependency-review.md` and an expiry date. Add a small CI check that fails after the expiry. Kiro suggests the earlier of 90 days or pubnet enablement (R26.18). The product owner approves the exceptions in writing, and the 0.3.0 changelog names them.
2. **RUSTSEC-2026-0387 rationale.**
   - In the core it is reached only through `k256`: EVM transaction signing through Alloy `PrivateKeySigner`, and BIP-32 secp256k1 derivation.
   - EVM message and typed-data signing, TRON and Bitcoin use libsecp256k1. Stellar and Solana do not use it.
   - The advisory names APIs from crypto-bigint 0.6 and 0.7, so its effect on 0.5.5 is not confirmed.
   - Exploitation needs a local, co-resident timing observer on the user's device.
   - It is not introduced by the Stellar work: it is present at `9918187`.
   - Follow-up, in a separate change: either upgrade the secp256k1 stack with EVM and derivation regression vectors, or route EVM transaction signing through libsecp256k1 as messages already are.
3. **RUSTSEC-2026-0620 rationale.**
   - In 4.1.3 the affected AVX-512 backend is used only when the crate is built with a nightly compiler and runs on an x86_64 CPU with `avx512ifma` and `avx512vl`.
   - Core CI and release use stable, the mobile targets are ARM, and the backend pins Rust 1.100.1 stable.
   - Keep that true with a CI check that release and backend workflows use a stable toolchain and set no `target-cpu=native`, `+avx512ifma` or `curve25519_dalek_backend` override.
   - Follow-up: the `ed25519-dalek` major upgrade, when Solana dependencies allow it.
4. **Do not use `--target-arch` filtering** as the main control. The core is also consumed on x86_64 desktops and CI hosts, and filtering would hide the finding instead of recording a decision.
5. After the exceptions are approved and committed:
   - rerun both audits (expect 0 vulnerabilities with 2 ignored), the eight-configuration matrix, Clippy and the native consumer;
   - merge to `main` and pass the post-merge checks;
   - create the annotated `v0.3.0` tag.

   Kiro re-verifies the tagged commit before ticking task 4.22 and Checkpoint 5.

## Backend (outside the core release, blocks Checkpoint 8)

The backend lockfile reports 19 vulnerabilities, none introduced by the serde_json update. Several affect the public HTTP surface that serves the Stellar gateway:

- actix-http 3.20.0:
  - request smuggling through chunked trailers (RUSTSEC-2026-0446);
  - unbounded and Brotli decompression (0448, 0455);
  - chunked-trailer and chunk-extension parsing (0552, 0553);
  - a header-timeout bypass (0554).
  - Patched in 3.21.3 or later.
- actix-web 4.13.0: compressed bodies can exhaust memory before extractor limits apply (0447). Patched in 4.18.2 or later. This interacts with the Stellar 16 KB `StellarBody` limit (B-9).
- url 2.5.8: stack overflow in `Url::origin()` (0592). Patched in 2.5.9.
- quinn-proto 0.11.18 (0523, 0524) and quinn-udp 0.5.14 (0538): patched in 0.11.19 and 0.5.16.
- Without a compatible fix: actix-files 0.6.10 (0443), cookie 0.16.2 (0594), libsqlite3-sys 0.30.1 (0459), protobuf 2.28.0 (0437), rkyv 0.7.46 (0235), rsa 0.9.10 (RUSTSEC-2023-0071), plus the same crypto-bigint and curve25519-dalek findings.

Recommendation for Antigravity:

- Take the semver-compatible updates (actix-http, actix-web, url, quinn) in a separately validated backend change.
- Assess the remaining ones against the backend's actual use.
- Include the resulting `cargo audit` with the Checkpoint 8 regression evidence.
- These are likely present on `develop` as well, so the fix may belong on the backend baseline rather than only on the Stellar branch.

## Verification of `4a56e1e`

| Check | Result |
| --- | --- |
| `cargo fmt --all -- --check` | Pass |
| `--no-default-features --features stellar --all-targets` | Pass, 23 tests |
| `--no-default-features --features stellar,signing-session,vault --all-targets` | Pass, 31 tests, including Properties 2, 8, 22 and 23 |
| `--no-default-features --features solana --all-targets` | Pass, 14 tests |
| `--no-default-features --features stellar,solana --all-targets` | Pass, 32 tests |
| `--no-default-features --features ed25519 --all-targets` | Pass, 5 tests |
| default, app configuration build, Clippy `--all-features`, `--all-features` tests, native consumer, module size report | Not rerun by Kiro. The local run stopped while compiling the default configuration, when the shell and background jobs on this machine stopped responding |
| `cargo audit --no-fetch` on all four lockfiles | As in the table above |

The five configurations rerun all compile the new serde 1.0.230 and serde_json 1.0.157, and their counts match the earlier run on `e507bd9`. The commit changes only lockfile versions, the inventory, docs and CI, with no source changes. So the remaining configurations are low risk, but Kiro has not verified them on `4a56e1e`. They must pass, together with the audit, on the final pre-tag commit that carries the exception file.
