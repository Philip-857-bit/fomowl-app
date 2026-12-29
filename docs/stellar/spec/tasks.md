# Implementation Plan: Stellar Native Integration

## Overview

This plan implements requirements.md Revision 9 and design.md revision 7 across three Git repositories, each in its own worktree and branch:

| Repository | Branch | Writer |
| --- | --- | --- |
| `C:\Users\HP\Desktop\owllet-core-stellar` (worktree of `owllet-core`) | `feat/stellar-core` | Codex |
| `fomowl_wallet/` | `feat/stellar-native` | Codex (Kiro only under `test/fixtures/stellar/acceptance/`, `tools/stellar_fixtures/`, `docs/stellar/`) |
| `backend/` | `feat/stellar-gateway` | Antigravity (Kiro only under `tests/fixtures/stellar/acceptance/` and `docs/contracts/stellar/v1/`) |

Every task names its owner, repository, owned files, allowed integration edits to existing files, and a verification command. New handwritten production files over 300 lines need a cohesion review recorded in the design's exception register (R25.11). Existing large files (`wallet_service.dart`, `storage_service.dart`, `blockchain_service.dart`, `networks.rs`, `middleware.rs`, `observability.rs`) receive only registration, dispatch or delegation edits (R25.14).

Verification shorthands used below (PowerShell, run from the repository root):

- **CORE**: `cargo fmt --all -- --check`; `cargo clippy --locked --all-targets --all-features -- -D warnings`; `cargo test --locked --all-targets --all-features`
- **ADAPTER**: `cargo fmt --manifest-path rust/Cargo.toml --all -- --check`; `cargo clippy --locked --manifest-path rust/Cargo.toml --all-targets --all-features -- -D warnings`; `cargo test --locked --manifest-path rust/Cargo.toml --all-targets --all-features`
- **APP**: `flutter analyze`; `flutter test --concurrency=2 <path>`
- **BACKEND**: `cargo fmt --all -- --check`; `cargo clippy --all-targets --all-features --locked -- -D warnings`; `cargo test --locked stellar`

Property tests use `proptest` in Rust (256 cases) and `glados` in Dart (at least 100 runs). Each is tagged `Feature: stellar-native-integration, Property N`. Both libraries are new dev-dependencies, added in the first task that needs them.

## Tasks

- [x] 1. Shared contract, spec copy and independent fixtures
  - [x] 1.1 Draft Shared_Contract v1
    - Owner: Kiro. Repository: `backend/`. Files: `docs/contracts/stellar/v1/README.md`, `openapi.yaml`, `errors.md` (codes and Definitive_Rejection list), `freshness.md` (freshness limits, bounds, retry and escalation schedule, journal bounds), `maintenance.md` (maintenance and emergency matrix), `providers.md` (endpoint candidate lists).
    - Content follows design sections "Versioned API contracts", "Freshness and bounds" and "Maintenance and feature policy", plus provider and Redis findings from tasks 2.3 and 2.4.
    - Verify: Codex and Antigravity record acceptance with the accepted commit in `README.md`.
    - Done 2026-12-26: revision 1.0.0-draft.3 accepted by Codex and Antigravity against `openapi.yaml` SHA-256 `570B6DB0BBE2CEE6965413E2BDC19C3198B4C146E1FF2AE24F58093638326896`; frozen in backend commit `06d6e9a0f6ff04df949e69e7f8dd37b55878f9b0` on `feat/stellar-gateway`; register updated in the following backend commit.
    - _Requirements: 19.1, 19.2, 19.8, 19.14, 19.15, 25.1, 25.2, 25.6_
  - [x] 1.2 Copy the spec into the mobile repository
    - Owner: Kiro. Repository: `fomowl_wallet/`. Files: `docs/stellar/spec/requirements.md`, `docs/stellar/spec/design.md`, `docs/stellar/spec/tasks.md`, `docs/stellar/spec/SOURCE.md` (copy date).
    - Verify: `git -C fomowl_wallet status --short docs/stellar/spec` lists the four files.
    - _Requirements: 25.3_
  - [x] 1.3 Build the independent fixture generator
    - Owner: Kiro. Repository: `fomowl_wallet/`. Files: `tools/stellar_fixtures/package.json` (exact `@stellar/stellar-sdk` version; `@stellar/stellar-base` is deprecated), `package-lock.json`, `generate.mjs`, `validate-contract.mjs`, `PROVENANCE.md` (SDK name, version, lockfile hash, date).
    - The generator imports no production code and uses only public SEP-0005 mnemonics and the testnet passphrase.
    - Verify: `npm ci --prefix tools/stellar_fixtures`; `node tools/stellar_fixtures/generate.mjs --check` (regeneration is byte-identical).
    - _Requirements: 26.3, 26.13_
  - [x] 1.4 Generate derivation, envelope and negative-network fixtures
    - Owner: Kiro. Repository: `fomowl_wallet/`. Files: `test/fixtures/stellar/acceptance/derivation/`, `envelopes/`, `negative-network/`.
    - Covers SEP-0005 Tests 1 and 2, the MetaMask cross-check, six operation envelopes with payload hex, hash and signature, and every negative case in R26.9.
    - Verify: `node tools/stellar_fixtures/generate.mjs --check`.
    - _Requirements: 26.1, 26.2, 26.9_
  - [x] 1.5 Generate memo, reserve, asset and contract fixtures
    - Owner: Kiro. Repository: `fomowl_wallet/`. Files: `test/fixtures/stellar/acceptance/memo/`, `reserves/`, `assets/`, `contract/`.
    - Verify: `node tools/stellar_fixtures/generate.mjs --check`.
    - _Requirements: 26.4, 26.5, 26.6, 26.10, 26.11_
  - [x] 1.6 Generate discovery, submission, compatibility, maintenance and Horizon-only fixtures
    - Owner: Kiro. Repositories: `fomowl_wallet/` (`test/fixtures/stellar/acceptance/discovery/`, `submission/`, `compatibility/`) and `backend/` (`tests/fixtures/stellar/acceptance/` copies of `envelopes/`, `negative-network/`, `contract/`, plus `maintenance/` and `horizon-only/`).
    - Submission fixtures are event scripts for the journal model. Discovery fixtures include EVM, Solana, TRON and Bitcoin regression cases.
    - Verify: `node tools/stellar_fixtures/generate.mjs --check`.
    - _Requirements: 26.7, 26.8, 26.12, 26.19, 26.20, 26.21_
  - [x] 1.7 Write the independent signing review checklist
    - Owner: Kiro. Repository: `fomowl_wallet/`. File: `docs/stellar/signing-review-checklist.md`.
    - Covers hash-versus-payload signing, decorated hint, network binding, envelope shape, verifier completeness, vault binding and zeroization.
    - Verify: checklist references every property in design "Correctness Properties" for Stellar_Core.
    - _Requirements: 26.15_

- [x] 2. Offline implementation prerequisites
  - These tasks produce the evidence that offline implementation needs: dependency reviews, the core base, and provider and Redis findings that can be established without production credentials. Items that need a live deployment or Owllet's credentials are recorded as unverified here and closed by the live gates in tasks 14.1–14.4, which never block offline implementation against the validated fixtures.
  - [x] 2.1 Review core Stellar dependencies
    - Owner: Codex. Repository: `owllet-core`. File: `docs/stellar-dependency-review.md` (new).
    - Run `cargo tree -e features` with a scratch `stellar-xdr = "=30.0.0"` (`default-features = false, features = ["std"]`) in a throwaway branch; record licenses, transitive crates, Android release library size delta and the Rust 1.87 minimum against the app's CI toolchain. Choose Option A or Option B.
    - Verify: review document committed; scratch branch deleted.
    - _Requirements: 15.1_
  - [x] 2.2 Review backend Stellar dependencies
    - Owner: Antigravity. Repository: `backend/`. File: `docs/stellar/dependency-review.md` (new).
    - `stellar-xdr = "30.0.0"` with `default-features = false, features = ["std", "base64"]` against Rust 1.100.1; `cargo audit` result.
    - Verify: report records toolchain, transitive crates, licenses and audit results; it is committed with the contract-freeze commit (task 3).
    - Status 2026-12-26: report written; findings recorded under B13. Commit pending with task 3.
    - _Requirements: 1.9, 16.22, 19.13_
  - [x] 2.3 Record provider and Horizon capability evidence available offline
    - Owner: Antigravity. Repository: `backend/`. File: `docs/integrations/stellar-providers.md` (new, Bitcoin provider doc style).
    - From documentation and unauthenticated public endpoints, without credentials or broadcasts: documented URLs and free-tier terms, Horizon account, trustline, data and flag fields, `Latest-Ledger` on account reads, exact ledger lookups, root `history_elder_ledger` and retention, SDF fallback limits. Everything that needs Owllet's keys or a relay is recorded as unverified with the live gate that closes it (14.2, 14.3).
    - Verify: document lists each capability as verified (with evidence source) or unverified, with the date; committed with task 3.
    - Status 2026-12-26: report written. Public capabilities and the coherent-observation rule verified; Owllet's Alchemy and Ankr plan facts, including the Ankr Stellar RPC keyed path, unverified (B24, task 14.3); asynchronous relay success unverified (B22, task 14.2).
    - _Requirements: 20.1, 20.10, 20.11, 20.12, 16.12_
  - [x] 2.4 Record Redis compatibility evidence available offline
    - Owner: Antigravity. Repository: `backend/`. File: `docs/integrations/stellar-providers.md` (Redis section).
    - From the repository: Redis crate and features, connection manager, Lua script precedent and multi-instance support. Production service, Lua `EVAL`, `PX` expiry, latency, quota, replica count and deploy overlap are recorded as unverified and closed by tasks 14.1 and 14.4.
    - Verify: section lists each item as verified or unverified; committed with task 3. Until the live gates close, the topology counts as unknown and offline tests use the Redis test double.
    - Status 2026-12-26: repository code verified; production items unverified (B19).
    - _Requirements: 16.37, 16.38, 16.39, 20.15_
  - [x] 2.5 Agree the owllet-core base and version
    - Owner: Codex. Repository: `owllet-core`. File: `CHANGELOG.md` (planned `0.3.0` entry header).
    - Record the base commit for `feat/stellar-core` (the pinned `9918187…` or a tagged successor).
    - Recorded 2026-12-26: base `9918187371812e059bb4a6a07b8550c33318f43c`; local review commit `b0406c1935f180138491d69289d8ee58907e65d9` (tasks 2.1 and 2.5, not pushed); version 0.3.0 planned, not tagged.
    - Verify: `git -C C:\Users\HP\Desktop\owllet-core-stellar merge-base HEAD 9918187371812e059bb4a6a07b8550c33318f43c` returns the recorded base.
    - _Requirements: 25.9_

- [x] 3. Checkpoint: contract freeze (offline implementation may start)
  - Shared_Contract v1 accepted by Codex and Antigravity against one recorded `openapi.yaml` SHA-256 and commit; the contract package, fixtures and Antigravity's reports committed; `generate.mjs --check` and `validate-contract.mjs` pass; tasks 2.1–2.5 complete. B19, B24 and live B22 do not block this checkpoint; they gate the live functionality listed in tasks 14.1–14.4. Ensure all tests pass, ask the user if questions arise.
  - Done 2026-12-26: contract snapshot backend `06d6e9a` (`feat/stellar-gateway`); fixtures, tooling, reports and spec copy committed on `fomowl_wallet` `feat/stellar-native`; `npm ci`, `generate.mjs --check` (26 files) and `validate-contract.mjs` (152 cases) pass. Live gates 14.1–14.4 (B19, B22 live relay, B24) and B7, B8, B9 remain mandatory for the live functionality they name.

- [ ] 4. Stellar_Core in owllet-core
  - [x] 4.1 Split SLIP-10 into the `ed25519` primitive feature
    - Owner: Codex. Repository: `owllet-core`. Integration edits: `Cargo.toml` (add `ed25519`, make `solana` enable it, declare `stellar` with optional `ed25519-dalek` and, per task 2.1, `stellar-xdr`), `src/accounts/derivation/mod.rs` (gate on `ed25519`), feature-matrix CI workflow (add the design's build matrix).
    - Verify: CORE; `cargo build --locked --no-default-features --features ed25519`; `cargo build --locked --no-default-features --features solana`; existing Solana vectors unchanged.
    - _Requirements: 2.1_
  - [x] 4.2 Implement Stellar network and derivation
    - Owner: Codex. Repository: `owllet-core`. Files: `src/accounts/stellar.rs`, `tests/stellar_vectors.rs`. Integration edit: `src/accounts/mod.rs` declaration.
    - Interfaces: `StellarNetwork`, `passphrase`, `network_id`, `from_passphrase`, `derive_stellar_account_from_seed`.
    - Verify: CORE; `cargo test --locked --no-default-features --features stellar stellar_vectors`.
    - _Requirements: 1.1, 1.2, 2.1, 2.2, 2.3, 2.4, 2.5, 2.11_
  - [x] 4.3 Write property test for derivation equivalence
    - **Property 6: Derivation equivalence**
    - **Validates: Requirements 2.1, 2.2**
    - File: `tests/stellar_properties.rs` (test-only SLIP-10 reference). Verify: `cargo test --locked --all-features --test stellar_properties property_6`.
  - [x] 4.4 Implement StrKey for G and M addresses
    - Owner: Codex. Repository: `owllet-core`. File: `src/accounts/stellar_strkey.rs`. Integration edit: `src/accounts/mod.rs`.
    - Verify: CORE.
    - _Requirements: 2.6, 13.1, 13.8_
  - [x] 4.5 Write property test for StrKey round trip and corruption detection
    - **Property 7: StrKey round trip and corruption detection**
    - **Validates: Requirements 2.6, 2.8, 13.1, 13.8, 19.5**
    - File: `tests/stellar_properties.rs`. Verify: `cargo test --locked --all-features --test stellar_properties property_7`.
  - [x] 4.6 Implement memo and amount rules
    - Owner: Codex. Repository: `owllet-core`. Files: `src/transactions/stellar_memo.rs`, `src/transactions/stellar_amount.rs`. Integration edit: `src/transactions/mod.rs`.
    - Verify: CORE.
    - _Requirements: 7.4, 7.5, 7.6, 11.1, 11.3, 11.4, 11.5, 11.6, 11.7, 11.8, 11.9, 11.10, 11.11, 11.12, 11.13, 11.17, 11.18, 13.11_
  - [x] 4.7 Write property test for amount round trip
    - **Property 12: Amount round trip**
    - **Validates: Requirements 7.4, 7.5, 7.6, 19.10**
    - File: `tests/stellar_properties.rs`. Verify: `cargo test --locked --all-features --test stellar_properties property_12`.
  - [x] 4.8 Write property test for memo round trip
    - **Property 18: Memo round trip**
    - **Validates: Requirements 11.1, 11.3, 11.6, 11.7, 11.11, 11.13, 11.17, 13.11, 17.4**
    - File: `tests/stellar_properties.rs`. Verify: `cargo test --locked --all-features --test stellar_properties property_18`.
  - [x] 4.9 Write property test for memo validation
    - **Property 19: Memo validation**
    - **Validates: Requirements 11.4, 11.5, 11.8, 11.12, 11.18**
    - File: `tests/stellar_properties.rs`. Verify: `cargo test --locked --all-features --test stellar_properties property_19`.
  - [x] 4.10 Implement intents, intent validation and the transaction builder
    - Owner: Codex. Repository: `owllet-core`. File: `src/transactions/stellar.rs`.
    - Interfaces: `StellarAsset`, `StellarOperationIntent`, `StellarTransactionIntent`, `validate_stellar_intent`, `build_stellar_transaction`. One operation, no operation source, time bounds only, `max_time` at most 300 s after ledger close, ChangeTrust limit `i64::MAX` for add and 0 for remove, muxed destinations only for Payment.
    - Verify: CORE.
    - _Requirements: 8.7, 10.1, 13.2, 13.5, 13.10, 15.1, 15.2, 15.3, 15.5, 15.6, 15.9, 15.11, 15.12, 24.5_
  - [x] 4.11 Implement signature payload, transaction hash and envelope codec
    - Owner: Codex. Repository: `owllet-core`. Files: `src/transactions/stellar_payload.rs`, `src/transactions/stellar_envelope.rs`.
    - Verify: CORE; Kiro `envelopes/` fixtures match payload hex and hash.
    - _Requirements: 1.1, 15.10, 15.16, 15.17_
  - [x] 4.12 Write property test for the network-bound hash
    - **Property 1: Network-bound hash**
    - **Validates: Requirements 1.1, 1.2, 15.16, 15.17**
    - File: `tests/stellar_properties.rs`. Verify: `cargo test --locked --all-features --test stellar_properties property_1`.
  - [x] 4.13 Implement the typed Stellar signer
    - Owner: Codex. Repository: `owllet-core`. File: `src/signing/stellar.rs`. Integration edit: `src/signing/mod.rs`.
    - Interfaces: `SignerKey`, `StellarSigner`, `Ed25519HashSigner` (signs the 32-byte hash only; hint = last 4 key bytes).
    - Verify: CORE.
    - _Requirements: 3.11, 15.18, 15.19_
  - [x] 4.14 Write property test for signing over the transaction hash
    - **Property 2: Signature over the Transaction_Hash**
    - **Validates: Requirements 15.18, 15.19, 15.20**
    - File: `tests/stellar_properties.rs`. Verify: `cargo test --locked --all-features --test stellar_properties property_2`.
  - [x] 4.15 Implement envelope-versus-intent verification
    - Owner: Codex. Repository: `owllet-core`. File: `src/transactions/stellar_verify.rs` (split operation comparisons into `stellar_verify_operation.rs` if over 300 lines).
    - Interface: `verify_stellar_envelope` returning `StellarMismatch`.
    - Verify: CORE.
    - _Requirements: 15.4, 15.5, 15.6, 15.7, 15.8, 15.13, 15.15, 15.20_
  - [x] 4.16 Write property test for the build, sign and decode round trip
    - **Property 22: Build, sign and decode round trip**
    - **Validates: Requirements 10.1, 11.14, 13.2, 15.2, 15.3, 15.15**
    - File: `tests/stellar_properties.rs`. Verify: `cargo test --locked --all-features --test stellar_properties property_22`.
  - [x] 4.17 Write property test for verifier mutation rejection
    - **Property 23: Verifier rejects every mutation**
    - **Validates: Requirements 15.4, 15.5, 15.6, 15.7, 15.8, 15.9, 15.11, 15.12, 15.13**
    - File: `tests/stellar_properties.rs`. Verify: `cargo test --locked --all-features --test stellar_properties property_23`.
  - [x] 4.18 Implement the Stellar signing session
    - Owner: Codex. Repository: `owllet-core`. File: `src/stellar_session.rs` (mirrors `bitcoin_session.rs`). Integration edit: `src/lib.rs` gate `all(stellar, signing-session)`.
    - Verify: CORE; `cargo test --locked --no-default-features --features stellar,signing-session`.
    - _Requirements: 3.2, 3.3, 3.6, 3.7, 15.4, 15.15, 15.20_
  - [x] 4.19 Implement the Stellar vault
    - Owner: Codex. Repository: `owllet-core`. File: `src/stellar_vault.rs` (mirrors `bitcoin_vault.rs`; AAD `owllet-wallet:v1:AES-256-GCM:stellar:{G}`). Integration edit: `src/lib.rs` gate `all(stellar, vault)`.
    - Verify: CORE; `cargo test --locked --no-default-features --features stellar,signing-session,vault`.
    - _Requirements: 3.1, 3.4, 3.5, 3.10_
  - [x] 4.20 Write property test for vault binding and tamper resistance
    - **Property 8: Vault binding and tamper resistance**
    - **Validates: Requirements 3.1, 3.4, 3.5**
    - File: `tests/stellar_properties.rs`. Verify: `cargo test --locked --all-features --test stellar_properties property_8`.
  - [x] 4.21 Run negative fixtures and the native consumer
    - Owner: Codex. Repository: `owllet-core`. Files: `tests/stellar_negative.rs`; Stellar self-test added to `examples/native-consumer/`.
    - Verify: `cargo test --locked --all-features --test stellar_negative`; `cargo run --locked --manifest-path examples/native-consumer/Cargo.toml -- --self-test`.
    - _Requirements: 26.2, 26.3, 26.9_
  - [ ] 4.22 Release owllet-core 0.3.0
    - Owner: Codex. Repository: `owllet-core`. Integration edits: `Cargo.toml` version, `CHANGELOG.md`, `DEPENDENCY_LICENSES.json` (`python scripts/package_internal_core.py --inventory-only`); annotated tag.
    - Verify: CORE; every build-matrix configuration from task 4.1; clean tree before tagging.
    - _Requirements: 25.9_
  - [x] 4.23 Add the module size report to owllet-core
    - Owner: Codex. Repository: `owllet-core`. Files: `scripts/module_size_report.py`; CI step.
    - Reports new handwritten `src/` files over 300 lines that lack an exception-register entry; excludes generated code.
    - Verify: `python scripts/module_size_report.py --base <base-commit>`.
    - _Requirements: 25.11, 25.12_

- [ ] 5. Checkpoint: Stellar_Core released
  - Core 0.3.0 tagged with all properties and fixtures passing. Ensure all tests pass, ask the user if questions arise.

- [ ] 6. Stellar gateway services
  - [ ] 6.1 Implement gateway network and StrKey modules
    - Owner: Antigravity. Repository: `backend/`. Files: `src/services/stellar/mod.rs`, `network.rs` (including `from_merchant_key`), `strkey.rs` (G, M and S detection). Integration edit: `src/services/mod.rs` declaration.
    - Verify: BACKEND, with Kiro StrKey fixtures.
    - _Requirements: 1.8, 1.12, 19.5, 19.6_
  - [ ] 6.2 Implement envelope verification
    - Owner: Antigravity. Repository: `backend/`. File: `src/services/stellar/envelope_verify.rs` (pure, no I/O; `authorized_signers` parameter). Integration edit: `Cargo.toml` per task 2.2.
    - Verify: BACKEND, with Kiro `envelopes/` and `negative-network/` fixtures.
    - _Requirements: 1.9, 1.10, 16.22, 19.13_
  - [ ] 6.3 Write property test for gateway network and hash verification
    - **Property 3: Gateway network and hash verification**
    - **Validates: Requirements 1.9, 1.10, 16.22, 16.23**
    - File: `src/services/stellar/envelope_verify_tests.rs`. Verify: `cargo test --locked property_3`.
  - [ ] 6.4 Validate gateway StrKey and envelope verification against independent fixtures
    - Owner: Antigravity. Repository: `backend/`. File: `src/services/stellar/acceptance_fixture_tests.rs` (reads `tests/fixtures/stellar/acceptance/`).
    - Every G, M and S StrKey fixture, every envelope fixture and every negative-network fixture produces the expected result.
    - Verify: `cargo test --locked acceptance_fixture`.
    - _Requirements: 19.5, 19.6, 26.3, 26.9_
  - [ ] 6.5 Implement provider configuration from existing credentials
    - Owner: Antigravity. Repository: `backend/`. File: `src/services/stellar/config.rs`. Integration edit: `src/config.rs` reads optional `STELLAR_HORIZON_URL` and `STELLAR_RPC_URL` only.
    - Builds candidate lists: pubnet Horizon from `ANKR_API_KEY` then SDF public; pubnet RPC from `ALCHEMY_API_KEY`, then the optional Ankr Stellar RPC from `ANKR_API_KEY` (used only after its startup probe passes with that key; skipped otherwise; never the keyless endpoint); testnet SDF endpoints; overrides first. HTTPS validation like `bitcoin_adapter::provider_urls`. No required Stellar variable.
    - Verify also against Kiro `providers/candidates.json`.
    - Verify: BACKEND.
    - _Requirements: 20.1, 20.2, 20.3, 20.5, 20.10, 20.11, 20.16, 20.17_
  - [ ]* 6.6 Write property test for provider URL validation
    - **Property 35: Provider URL validation**
    - **Validates: Requirements 20.2**
    - File: `src/services/stellar/config_tests.rs`. Verify: `cargo test --locked property_35`.
  - [ ] 6.7 Implement transport, outbound budget and metrics
    - Owner: Antigravity. Repository: `backend/`. Files: `src/services/stellar/transport.rs` (shared `reqwest::Client`, 4 MiB cap, per-call timeouts), `provider_budget.rs` (code-constant token buckets), `metrics.rs` (fixed labels). Integration edit: `src/main.rs` metric installation.
    - Verify: BACKEND.
    - _Requirements: 19.12, 20.4, 20.5, 20.13, 20.15_
  - [ ]* 6.8 Write property test for the outbound provider budget
    - **Property 45: Outbound provider budget**
    - **Validates: Requirements 20.13**
    - File: `src/services/stellar/provider_budget_tests.rs`. Verify: `cargo test --locked property_45`.
  - [ ] 6.9 Implement the provider trait and Horizon and RPC adapters
    - Owner: Antigravity. Repository: `backend/`. Files: `src/services/stellar/provider.rs` (fixed routing, capability probe, read failover), `horizon_adapter.rs`, `rpc_adapter.rs`.
    - Verify: BACKEND with loopback providers.
    - _Requirements: 7.9, 14.1, 14.2, 20.6, 20.8, 20.12_
  - [ ]* 6.10 Write property test for the fee floor
    - **Property 28: Fee floor**
    - **Validates: Requirements 14.2**
    - File: `src/services/stellar/provider_tests.rs`. Verify: `cargo test --locked property_28`.
  - [ ] 6.11 Implement shared caches
    - Owner: Antigravity. Repository: `backend/`. File: `src/services/stellar/cache.rs` (existing Redis manager when present, in process otherwise; coalescing).
    - Verify: BACKEND.
    - _Requirements: 20.14, 20.15_
  - [ ]* 6.12 Write property test for the shared cache
    - **Property 46: Shared cache**
    - **Validates: Requirements 20.14**
    - File: `src/services/stellar/cache_tests.rs`. Verify: `cargo test --locked property_46`.
  - [ ] 6.13 Implement account, sequence, destination and activity assembly
    - Owner: Antigravity. Repository: `backend/`. File: `src/services/stellar/account_service.rs`.
    - Complete-or-unavailable accounts built from account and asset reads only, with no history query; coherent `SequenceObservation` (`Latest-Ledger` plus exact `GET /ledgers/{L}`); SEP-29 status; trustline status; activity with coverage and `no_activity_in_coverage`.
    - Verify: BACKEND, with Kiro `horizon-only/` fixtures.
    - _Requirements: 5.9, 5.10, 5.11, 10.11, 12.1, 18.1, 18.2, 18.3, 18.4, 18.5, 19.22, 19.26_
  - [ ] 6.14 Write property test for complete-or-unavailable responses
    - **Property 44: Complete or unavailable**
    - **Validates: Requirements 19.22**
    - File: `src/services/stellar/account_service_tests.rs`. Verify: `cargo test --locked property_44`.
  - [ ] 6.15 Implement history normalization
    - Owner: Antigravity. Repository: `backend/`. File: `src/services/stellar/history_service.rs`.
    - Verify: BACKEND.
    - _Requirements: 17.1, 17.2, 17.3, 20.8_
  - [ ] 6.16 Implement status reconciliation and sequence lookup
    - Owner: Antigravity. Repository: `backend/`. Files: `src/services/stellar/status_reconciler.rs`, `sequence_lookup.rs` (five-page bounded scan with `include_failed=true`, requested-source records only, `scanStop`, `scanExhausted`, nullable `scannedMinSequence`, failed matches with fee, next-page URLs from the validated base, never HAL `_links`).
    - Verify: BACKEND, with Kiro `horizon-only/` and `contract/` sequence-lookup fixtures.
    - _Requirements: 16.13, 16.26, 16.41, 16.42, 19.14_
  - [ ] 6.17 Write property test for gateway result mapping
    - **Property 27: Gateway result mapping**
    - **Validates: Requirements 16.26, 18.3, 18.4, 18.5**
    - File: `src/services/stellar/status_reconciler_tests.rs`. Verify: `cargo test --locked property_27`.
  - [ ] 6.18 Implement the submission lease and coordinator
    - Owner: Antigravity. Repository: `backend/`. Files: `src/services/stellar/submit_lease.rs` (`LeaseStore`, Redis store on the existing manager, process store only for a verified single-process topology, startup check, `STELLAR_COORDINATION_UNAVAILABLE` before relay otherwise, no runtime downgrade), `submit_coordinator.rs` (single-target relay, stable-outcome cache, `in_flight`, `relayAttempted`, result classes).
    - Verify: BACKEND with a Redis test double with and without script support.
    - _Requirements: 16.23, 16.24, 16.25, 16.37, 16.38, 16.39, 16.40, 20.6_
  - [ ] 6.19 Write property test for the submission lease
    - **Property 29: Submission lease**
    - **Validates: Requirements 16.25, 16.37, 16.39, 16.40**
    - File: `src/services/stellar/submit_lease_tests.rs`. Verify: `cargo test --locked property_29`.
  - [ ] 6.20 Implement the approved asset list
    - Owner: Antigravity. Repository: `backend/`. File: `src/services/stellar/assets.rs` (XLM and Circle USDC per network).
    - Verify: BACKEND.
    - _Requirements: 8.3_
  - [ ] 6.21 Write property test for the sequence lookup scan
    - **Property 47: Sequence lookup scan**
    - **Validates: Requirements 16.13, 16.41, 16.42**
    - File: `src/services/stellar/sequence_lookup_tests.rs`. Verify: `cargo test --locked property_47`.
  - [ ] 6.22 Write property test for balances independent of history
    - **Property 48: Balances independent of history**
    - **Validates: Requirements 17.12, 19.26**
    - File: `src/services/stellar/account_service_tests.rs`. Verify: `cargo test --locked property_48`.

- [ ] 7. Stellar gateway routes, policy and middleware delegation
  - [ ] 7.1 Implement route scaffolding, DTOs, errors, secret guard and authentication
    - Owner: Antigravity. Repository: `backend/`. Files: `src/routes/blockchain/stellar/mod.rs` (scope, `JsonConfig` limits and no-echo error handler), `dto.rs` (`deny_unknown_fields`), `errors.rs`, `secret_guard.rs`, `auth.rs` (normalize EVM identity only, wrap `authorize_wallet_request`).
    - Verify: BACKEND, including an example test that each secret-material form is rejected.
    - _Requirements: 19.2, 19.3, 19.4, 19.6, 19.7, 19.8, 19.10, 19.15, 19.17_
  - [ ] 7.2 Write property test for strict request and envelope shape
    - **Property 34: Strict request and envelope shape**
    - **Validates: Requirements 19.4, 19.13**
    - File: `src/routes/blockchain/stellar/dto_tests.rs`. Verify: `cargo test --locked property_34`.
  - [ ] 7.3 Write property test for identity normalization
    - **Property 41: Identity normalization only**
    - **Validates: Requirements 19.17**
    - File: `src/routes/blockchain/stellar/auth_tests.rs`. Verify: `cargo test --locked property_41`.
  - [ ] 7.4 Implement handlers and register the sub-scope
    - Owner: Antigravity. Repository: `backend/`. Files: `src/routes/blockchain/stellar/handlers_meta.rs`, `handlers_account.rs`, `handlers_history.rs`, `handlers_submit.rs`, `handlers_status.rs`. Integration edits: `src/routes/blockchain/mod.rs` declaration; `networks.rs` mounts `/{networkKey}/stellar/v1` only.
    - Handlers parse, authorize, check limits, call one service and map the result.
    - Verify: BACKEND; existing merchant and Bitcoin tests unchanged (`cargo test --locked`).
    - _Requirements: 19.1, 19.11, 19.16, 22.9, 24.6_
  - [ ]* 7.5 Write property test for unconfigured network keys
    - **Property 38: Unconfigured network keys**
    - **Validates: Requirements 1.8**
    - File: `src/routes/blockchain/stellar/handlers_tests.rs`. Verify: `cargo test --locked property_38`.
  - [ ] 7.6 Implement per-wallet rate limits
    - Owner: Antigravity. Repository: `backend/`. File: `src/services/stellar/rate_limit.rs` (existing Redis or in process).
    - Verify: BACKEND.
    - _Requirements: 19.9, 19.24_
  - [ ] 7.7 Implement maintenance and emergency policy and runtime fields
    - Owner: Antigravity. Repository: `backend/`. File: `src/routes/blockchain/stellar/maintenance_policy.rs` (pure). Integration edits: `src/middleware.rs` delegates Stellar paths; `src/services/runtime_config.rs` adds `stellar_enabled`, `stellar_testnet_enabled`, `stellar_emergency_shutdown` (defaults false).
    - Verify: BACKEND; existing maintenance tests unchanged.
    - _Requirements: 19.18, 19.19, 19.20, 19.25, 22.1_
  - [ ] 7.8 Write property test for maintenance and feature policy
    - **Property 40: Maintenance and feature policy**
    - **Validates: Requirements 19.18, 19.19, 19.20, 19.25**
    - File: `src/routes/blockchain/stellar/maintenance_policy_tests.rs`. Verify: `cargo test --locked property_40`.
  - [ ] 7.9 Implement redaction for Stellar payloads
    - Owner: Antigravity. Repository: `backend/`. Integration edits: `src/middleware.rs` (omit `/stellar/v1/` response bodies, add redaction keys and patterns), `src/observability.rs` (S-StrKey and envelope patterns).
    - Verify: BACKEND with synthetic values.
    - _Requirements: 19.21_
  - [ ] 7.10 Write property test for redaction
    - **Property 42: Redaction**
    - **Validates: Requirements 19.21**
    - File: `src/routes/blockchain/stellar/redaction_tests.rs`. Verify: `cargo test --locked property_42`.
  - [ ] 7.11 Write gateway integration tests
    - Owner: Antigravity. Repository: `backend/`. File: `src/routes/blockchain/stellar/integration_tests.rs` (loopback Horizon and RPC, Redis double, no Redis).
    - Scenarios: Horizon-only, with RPC, existing keys absent, invalid override, maintenance matrix, emergency shutdown, two-replica submission, lost response, `TRY_AGAIN_LATER`, budget exhaustion. Update `docs/integrations/stellar-providers.md` with final behavior.
    - Verify: BACKEND; `cargo test --verbose --locked`; `cargo audit`.
    - _Requirements: 16.37, 20.7, 20.12, 26.20, 26.21_
  - [ ] 7.12 Add the module size report to the backend
    - Owner: Antigravity. Repository: `backend/`. Files: `scripts/check_module_size.py`; CI step in `.github/workflows/rust.yml`.
    - Verify: `python scripts/check_module_size.py --base <base-commit>`.
    - _Requirements: 25.11, 25.12, 25.15_

- [ ] 8. Checkpoint: gateway complete
  - All gateway properties, fixtures and integration tests pass; merchant, Centiiv and Bitcoin behavior unchanged. Ensure all tests pass, ask the user if questions arise.

- [ ] 9. Flutter foundation
  - [ ] 9.1 Pin core 0.3.0 and add the bridge modules
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `rust/src/api/stellar_account.rs`, `stellar_vault.rs`, `stellar_signing_account.rs`, `stellar_transaction.rs`. Integration edits: `rust/Cargo.toml` and `rust/consumers/owllet-core-smoke/Cargo.toml` (tag, `stellar` feature), lockfiles, `rust/src/api/mod.rs`, `rust/SDK_DEPENDENCY.md`; regenerate FRB bindings.
    - Bridge code only converts decimal-string DTOs, holds opaque handles and maps errors.
    - Verify: ADAPTER; `flutter_rust_bridge_codegen generate`; `cargo clippy --locked --manifest-path rust/consumers/owllet-core-smoke/Cargo.toml --all-targets -- -D warnings`.
    - _Requirements: 3.2, 3.3, 3.7, 22.7, 25.9_
  - [ ] 9.2 Implement the Dart crypto facade and FFI tests
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/services/stellar/crypto/stellar_native_crypto.dart`, `test/stellar/crypto/stellar_native_crypto_ffi_test.dart`.
    - Verify: `$env:FRB_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR='<repo>/rust/target/debug/'; flutter test --concurrency=1 test/stellar/crypto`.
    - _Requirements: 2.11, 3.2, 3.4, 3.5, 3.8_
  - [x] 9.3 Add the Stellar family with explicit decoding
    - Owner: Codex. Repository: `fomowl_wallet/`. Integration edits: `lib/models/chain.dart` (`ChainFamily.stellar`, `tryFromWireValue`, `NetworkKey.stellar`), `lib/models/wallet_account.dart` (ignore `stellar` keys), exhaustive switches in existing services, `lib/services/blockchain_service.dart` (dispatch to Stellar views; separate `stellar_active_network_v1` key).
    - Verify: APP `test/` (full suite).
    - _Requirements: 1.6, 1.7, 1.11, 4.8, 22.10_
  - [x]* 9.4 Write property test for the family codec
    - **Property 4: Family codec**
    - **Validates: Requirements 1.6, 1.7, 1.11**
    - File: `test/stellar/models/chain_family_codec_property_test.dart`. Verify: APP `test/stellar/models`.
  - [x] 9.5 Add Stellar value types
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/models/stellar/*.dart` (account state, ledger params, asset, destination, memo input, intent, journal entry, terminal record, history item, cached value, sequence observation).
    - Verify: APP `test/stellar/models`.
    - _Requirements: 1.3, 7.4, 19.23_
  - [x] 9.6 Implement Stellar account and public stores
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/services/stellar/account/stellar_account_store.dart`, `stellar_public_store.dart`. Integration edit: `lib/services/storage_service.dart` removal and reset delegate deletion.
    - Verify: APP `test/stellar/account`.
    - _Requirements: 1.3, 3.6, 4.8, 4.9, 4.11_
  - [ ] 9.7 Implement restart-safe provisioning
    - Owner: Codex. Repository: `fomowl_wallet/`. File: `lib/services/stellar/account/stellar_provisioning_service.dart`. Integration edit: `WalletService._initializeDerivedWallet` calls `ensureWallet` when admitted.
    - Verify: APP `test/stellar/account`, including lock-during-provisioning and downgrade/re-upgrade fixtures.
    - _Requirements: 4.1, 4.2, 4.3, 4.4, 4.5, 4.6, 4.7, 4.10, 4.12_
  - [ ]* 9.8 Write property test for provisioning idempotence and legacy isolation
    - **Property 9: Provisioning idempotence and legacy isolation**
    - **Validates: Requirements 4.3, 4.8, 22.10**
    - File: `test/stellar/account/provisioning_property_test.dart`. Verify: APP `test/stellar/account`.
  - [x] 9.9 Implement rollout policy and admission
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/services/stellar/account/stellar_rollout_policy.dart` (pure), `stellar_admission_service.dart`. Integration edit: `lib/services/runtime_config_service.dart` parses the three Stellar fields.
    - Verify: APP `test/stellar/account`.
    - _Requirements: 1.5, 2.7, 22.1, 22.2, 22.3, 22.4, 22.5, 22.6, 22.8, 22.11, 22.12_
  - [x]* 9.10 Write property test for rollout admission
    - **Property 36: Rollout admission**
    - **Validates: Requirements 1.5, 22.2**
    - File: `test/stellar/account/rollout_policy_property_test.dart`. Verify: APP `test/stellar/account`.
  - [ ] 9.11 Implement cross-chain discovery exclusions and the save guard
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/services/discovery/discovery_exclusion_store.dart`, `discovery_save_guard.dart`, `test/discovery/cross_chain_regression_test.dart`. Integration edits: `storage_service.dart` (exclusion write before account-list update, delete with the last group account), `wallet_service.dart` (`_discoverSeedAccounts` saves through the guard; manual restore removes the exclusion).
    - Verify: APP `test/discovery` and the existing discovery tests, using Kiro's EVM, Solana, TRON and Bitcoin regression fixtures.
    - _Requirements: 18.24, 18.25, 18.26, 18.27, 18.28, 18.29, 18.30, 18.31, 18.32, 18.34, 26.19_
  - [ ] 9.12 Write property test for the discovery save guard
    - **Property 39: Discovery save guard**
    - **Validates: Requirements 18.31**
    - File: `test/discovery/save_guard_property_test.dart`. Verify: APP `test/discovery`.
  - [x] 9.13 Implement the gateway transport, codecs and endpoint clients
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/services/stellar/network/stellar_http_transport.dart` (session header, budgets, coalescing, Retry-After), `stellar_error_mapper.dart` (v1 and legacy middleware bodies), `codecs/*.dart`, `endpoints/*.dart`.
    - Verify: APP `test/stellar/network` with Kiro `contract/` fixtures.
    - _Requirements: 3.8, 18.18, 19.9, 21.9_
  - [x] 9.14 Write property test for secret-free gateway requests
    - **Property 33: No secret material crosses to the gateway**
    - **Validates: Requirements 3.8, 18.18, 19.6**
    - File: `test/stellar/network/no_secret_property_test.dart`. Verify: APP `test/stellar/network`.
  - [x]* 9.15 Write property test for network-scoped state
    - **Property 5: Network-scoped state**
    - **Validates: Requirements 1.3, 17.8**
    - File: `test/stellar/account/network_scope_property_test.dart`. Verify: APP `test/stellar/account`.

- [x] 10. Flutter pure policy modules
  - [x] 10.1 Implement activation and reserve rules
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/services/stellar/account/stellar_activation.dart`, `stellar_reserves.dart`.
    - Verify: APP `test/stellar/account` with Kiro `reserves/` fixtures.
    - _Requirements: 5.1, 5.2, 5.3, 5.4, 5.5, 5.6, 7.1, 7.2, 7.7, 7.8, 7.10, 7.11_
  - [x] 10.2 Write property test for activation classification
    - **Property 10: Activation classification**
    - **Validates: Requirements 5.1, 5.2, 5.3, 5.4, 5.5, 5.6, 5.11**
    - File: `test/stellar/account/activation_property_test.dart`. Verify: APP `test/stellar/account`.
  - [x] 10.3 Write property test for the reserve and spendability model
    - **Property 11: Reserve and spendability model**
    - **Validates: Requirements 7.1, 7.2, 7.7, 7.10**
    - File: `test/stellar/account/reserves_property_test.dart`. Verify: APP `test/stellar/account`.
  - [x] 10.4 Implement asset verification and trustline policy
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/services/stellar/assets/stellar_pinned_assets.dart`, `stellar_asset_verification.dart`, `stellar_trustline_policy.dart`.
    - Verify: APP `test/stellar/assets` with Kiro `assets/` fixtures.
    - _Requirements: 6.4, 6.5, 6.9, 8.1, 8.2, 8.4, 8.5, 8.8, 8.9, 8.10, 8.12, 8.13, 8.15, 10.2_
  - [x] 10.5 Write property test for asset verification
    - **Property 13: Asset verification**
    - **Validates: Requirements 8.1, 8.2, 8.4, 8.5, 8.15, 10.2**
    - File: `test/stellar/assets/asset_verification_property_test.dart`. Verify: APP `test/stellar/assets`.
  - [x]* 10.6 Write property test for the receive predicate
    - **Property 14: Receive predicate**
    - **Validates: Requirements 6.4, 6.5, 6.9, 8.9, 8.10**
    - File: `test/stellar/assets/receive_predicate_property_test.dart`. Verify: APP `test/stellar/assets`.
  - [x] 10.7 Implement operation selection and fee policy
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/services/stellar/transfers/stellar_operation_selector.dart`, `stellar_fee_policy.dart`.
    - Verify: APP `test/stellar/transfers`.
    - _Requirements: 9.1, 9.2, 9.3, 9.5, 9.10, 10.3, 10.10, 13.4, 13.5, 14.3, 14.5, 14.6, 14.7, 14.8, 14.9_
  - [x] 10.8 Write property test for operation selection
    - **Property 15: Operation selection**
    - **Validates: Requirements 9.1, 9.2, 9.3, 9.5, 13.5**
    - File: `test/stellar/transfers/operation_selector_property_test.dart`. Verify: APP `test/stellar/transfers`.
  - [x] 10.9 Implement memo source merge and the SEP-29 gate
    - Owner: Codex. Repository: `fomowl_wallet/`. File: `lib/services/stellar/transfers/stellar_memo_policy.dart` (parsing stays in Stellar_Core through the crypto facade).
    - Verify: APP `test/stellar/transfers` with Kiro `memo/` fixtures.
    - _Requirements: 11.14, 11.15, 12.2, 12.3, 12.4, 12.5, 12.6, 12.7, 12.8, 13.6_
  - [x] 10.10 Write property test for memo source merge
    - **Property 20: Memo source merge**
    - **Validates: Requirements 11.15, 13.6**
    - File: `test/stellar/transfers/memo_merge_property_test.dart`. Verify: APP `test/stellar/transfers`.
  - [x] 10.11 Write property test for the SEP-29 gate
    - **Property 21: SEP-29 memo gate**
    - **Validates: Requirements 12.2, 12.3, 12.4, 12.5, 12.6, 12.7**
    - File: `test/stellar/transfers/sep29_gate_property_test.dart`. Verify: APP `test/stellar/transfers`.
  - [x] 10.12 Implement the send gate
    - Owner: Codex. Repository: `fomowl_wallet/`. File: `lib/services/stellar/transfers/stellar_send_gate.dart` (typed block reasons, multi-signature guard).
    - Verify: APP `test/stellar/transfers`.
    - _Requirements: 8.8, 8.12, 8.13, 9.4, 9.10, 9.11, 10.3, 10.4, 10.5, 10.6, 10.7, 10.8, 10.9, 10.10, 14.7, 15.14_
  - [x] 10.13 Write property test for the send gate
    - **Property 16: Send gate**
    - **Validates: Requirements 8.8, 8.12, 8.13, 9.4, 9.10, 9.11, 10.3, 10.4, 10.5, 10.6, 10.7, 10.8, 10.9, 10.10, 14.7, 15.14**
    - File: `test/stellar/transfers/send_gate_property_test.dart`. Verify: APP `test/stellar/transfers`.
  - [x] 10.14 Implement the duplicate intent policy
    - Owner: Codex. Repository: `fomowl_wallet/`. File: `lib/services/stellar/submission/duplicate_intent_policy.dart`.
    - Verify: APP `test/stellar/submission`.
    - _Requirements: 16.30_
  - [x]* 10.15 Write property test for the duplicate intent warning
    - **Property 26: Duplicate intent warning**
    - **Validates: Requirements 16.30**
    - File: `test/stellar/submission/duplicate_intent_property_test.dart`. Verify: APP `test/stellar/submission`.

- [ ] 11. Flutter transaction and recovery flows
  - [ ] 11.1 Implement the intent service and signing coordinator
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/services/stellar/transfers/stellar_intent_service.dart` (Intent_ID, refresh after confirm, reconfirmation), `stellar_signing_coordinator.dart` (`SensitiveAccessGuard.verify`, vault open, sign, close).
    - Verify: APP `test/stellar/transfers`.
    - _Requirements: 3.9, 9.6, 9.7, 9.8, 9.9, 15.1, 15.5, 15.9, 16.1, 16.2_
  - [ ] 11.2 Write property test for reconfirmation on change
    - **Property 17: Reconfirmation on change**
    - **Validates: Requirements 9.7, 9.9, 12.8**
    - File: `test/stellar/transfers/reconfirmation_property_test.dart`. Verify: APP `test/stellar/transfers`.
  - [x] 11.3 Implement the source lock, journal state machine and evidence rules
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/services/stellar/submission/source_lock.dart`, `journal_state_machine.dart`, `submission_evidence.dart`.
    - Verify: APP `test/stellar/submission` with Kiro `submission/` event scripts.
    - _Requirements: 16.5, 16.7, 16.8, 16.9, 16.10, 16.11, 16.12, 16.13, 16.14, 16.15, 16.28, 16.29, 16.32, 16.34, 16.35_
  - [x] 11.4 Implement journal persistence and compaction
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/services/stellar/submission/journal_store.dart` (write, read-back, bounds, fail closed), `journal_codec.dart` (entries, attempts, terminal records).
    - Verify: APP `test/stellar/submission`.
    - _Requirements: 16.3, 16.4, 16.17, 16.19, 16.20, 16.36_
  - [x] 11.5 Write property test for submission state machine safety
    - **Property 24: Submission state machine safety**
    - **Validates: Requirements 16.1, 16.2, 16.3, 16.5, 16.6, 16.7, 16.8, 16.9, 16.10, 16.11, 16.12, 16.13, 16.14, 16.15, 16.16, 16.28, 16.29, 16.32, 16.34, 16.35**
    - File: `test/stellar/submission/journal_state_machine_property_test.dart` (model-based, crash injection at every step). Verify: APP `test/stellar/submission`.
  - [x] 11.6 Write property test for journal capacity and compaction
    - **Property 25: Journal capacity and compaction**
    - **Validates: Requirements 16.19, 16.20, 16.36**
    - File: `test/stellar/submission/journal_capacity_property_test.dart`. Verify: APP `test/stellar/submission`.
  - [x] 11.7 Implement the relay scheduler and reconciliation service
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/services/stellar/submission/relay_scheduler.dart`, `reconciliation_service.dart`.
    - One initial relay plus up to three identical-byte retries before `maxTime`; observation, escalation and needs-review schedule; pause on Emergency_Shutdown; read-only during rollout pause.
    - Verify: APP `test/stellar/submission`.
    - _Requirements: 16.6, 16.16, 16.18, 16.21, 16.27, 16.31, 16.33, 22.11, 22.12_
  - [x] 11.8 Implement history paging and merge
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/services/stellar/history/stellar_history_service.dart`, `stellar_history_merge.dart`.
    - History loading runs separately from account-state loading; a history failure, truncation or coverage limit never delays, hides or changes current balances.
    - Verify: APP `test/stellar/history`, including Kiro `compatibility/storage-and-policy.json` case `balances_independent_of_history`.
    - _Requirements: 17.4, 17.5, 17.8, 17.9, 17.10, 17.11, 17.12_
  - [x]* 11.9 Write property test for history merge idempotence
    - **Property 30: History merge idempotence**
    - **Validates: Requirements 17.5**
    - File: `test/stellar/history/history_merge_property_test.dart`. Verify: APP `test/stellar/history`.
  - [ ] 11.10 Implement Stellar discovery evidence, probe and catch-up scan
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/services/stellar/discovery/stellar_index_evidence.dart`, `stellar_discovery_probe.dart`, `stellar_catch_up_scan.dart`, `stellar_discovery_record_store.dart`. Integration edit: `wallet_service.dart` combines legacy and Stellar evidence through the evaluator.
    - Verify: APP `test/stellar/discovery` and the existing discovery tests.
    - _Requirements: 18.6, 18.7, 18.8, 18.9, 18.10, 18.11, 18.12, 18.13, 18.14, 18.15, 18.17, 18.19, 18.20, 18.33, 18.35_
  - [ ] 11.11 Write property test for discovery index evaluation
    - **Property 31: Discovery index evaluation**
    - **Validates: Requirements 17.11, 18.6, 18.7, 18.8, 18.33**
    - File: `test/stellar/discovery/index_evidence_property_test.dart`. Verify: APP `test/stellar/discovery`.
  - [ ] 11.12 Write property test for the scan model
    - **Property 32: Scan model**
    - **Validates: Requirements 18.8, 18.12, 18.19, 18.25, 18.26, 18.27, 18.35**
    - File: `test/stellar/discovery/scan_model_property_test.dart`. Verify: APP `test/stellar/discovery`.
  - [ ] 11.13 Write journal durability device tests
    - Owner: Codex. Repository: `fomowl_wallet/`. File: `integration_test/stellar_journal_durability_test.dart` (process kill during write, value-size bounds, restart read-back on Android and iOS).
    - Verify: `flutter test integration_test/stellar_journal_durability_test.dart -d <device>` on one Android and one iOS device.
    - _Requirements: 16.3, 16.20, 16.36_

- [ ] 12. Flutter presentation and localization
  - [ ] 12.1 Implement shared Stellar widgets
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/screens/wallet/stellar/widgets/stellar_ltr_text.dart`, `address_chunks.dart`, `network_badge.dart`, `reserve_breakdown.dart`, `memo_display.dart`, `block_reason_banner.dart`.
    - Verify: APP `test/stellar/widgets` (goldens, RTL, largest text scale, semantics).
    - _Requirements: 1.4, 21.4, 21.5, 21.6, 21.7_
  - [ ]* 12.2 Write property test for bidirectional isolation
    - **Property 37: Bidirectional isolation**
    - **Validates: Requirements 21.5**
    - File: `test/stellar/widgets/ltr_isolation_property_test.dart`. Verify: APP `test/stellar/widgets`.
  - [ ] 12.3 Implement receive and USDC setup screens
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/screens/wallet/stellar/receive/*`, `usdc_setup/*` (screen and view model each).
    - Verify: APP `test/stellar/screens`.
    - _Requirements: 2.7, 2.8, 2.9, 5.7, 5.8, 5.9, 6.1, 6.2, 6.3, 6.6, 6.7, 6.8, 7.3, 8.6, 8.11, 8.14_
  - [ ] 12.4 Write property test for unknown values in view models
    - **Property 43: Unknown never shown as zero**
    - **Validates: Requirements 19.23**
    - File: `test/stellar/screens/unknown_values_property_test.dart`. Verify: APP `test/stellar/screens`.
  - [ ] 12.5 Implement send, review and confirmation screens
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/screens/wallet/stellar/send/*`, `review/*`.
    - Memo type selection and conflicts, SEP-29 acknowledgement, M-address policy message, CreateAccount explanation, fee confirmation, reconfirmation, duplicate warning, public memo notice.
    - Verify: APP `test/stellar/screens`.
    - _Requirements: 9.6, 9.7, 11.2, 11.15, 11.16, 12.6, 13.3, 13.7, 14.4, 14.5, 16.30_
  - [ ] 12.6 Implement history, needs-review, discovery and safety-state screens
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `lib/screens/wallet/stellar/history/*`, `needs_review/*`; discovery messaging and removal warning wired through existing wallet screens by delegation.
    - Verify: APP `test/stellar/screens`.
    - _Requirements: 4.13, 13.9, 16.14, 16.28, 16.31, 17.6, 17.7, 17.9, 17.10, 18.16, 18.21, 18.22, 18.23, 18.28, 22.4, 22.6, 22.11_
  - [ ] 12.7 Add Stellar strings in all eight languages
    - Owner: Codex. Repository: `fomowl_wallet/`. Integration edits: `lib/l10n/app_*.arb`. Files: `test/stellar/l10n/arb_completeness_test.dart`, `test/stellar/l10n/error_code_mapping_test.dart`.
    - Verify: `flutter gen-l10n`; APP `test/stellar/l10n`.
    - _Requirements: 21.1, 21.2, 21.3, 21.8, 21.9_
  - [x] 12.8 Add modularity checks to the app
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `tools/module_size_report.dart`, `tools/stellar_import_boundary_check.dart`; CI steps.
    - Verify: `dart run tools/module_size_report.dart --base <base-commit>`; `dart run tools/stellar_import_boundary_check.dart`.
    - _Requirements: 25.10, 25.11, 25.12, 25.13, 25.15_

- [ ] 13. Checkpoint: app complete
  - All app properties, widget tests and the existing suite pass (`flutter test --concurrency=2`). Ensure all tests pass, ask the user if questions arise.

- [ ] 14. Live deployment verification gates, integration and validation
  - Tasks 14.1–14.4 are live verification gates. They may run any time after task 3 and are scheduled here so they never block offline implementation. Each gate is mandatory before the live functionality it names is enabled; until it closes, that functionality stays off and the gateway keeps its fail-closed defaults (shared coordination required, unverified candidates skipped). No gate submits a pubnet transaction, reads wallet secrets or commits provider keys.
  - [ ] 14.1 Live gate B19 (staging): verify coordination for the staging gateway
    - Owner: Antigravity. Repository: `backend/`. File: `docs/integrations/stellar-providers.md` (Redis section, staging results).
    - On the staging deployment: the `submit_lease.rs` startup check result (Lua `EVAL`, owner-checked scripts, `PX` expiry), Redis latency from the staging region, replica count and deploy overlap. If staging is verified single-process, record the evidence that selects the in-process store.
    - Gates: any `/submit` relay through the staging gateway (task 14.5). Until it closes, staging `/submit` returns `STELLAR_COORDINATION_UNAVAILABLE`.
    - Verify: report records the check output and topology with date; `owllet_stellar_submit_total{scope}` shows the expected scope on staging.
    - _Requirements: 16.37, 16.38, 16.39, 16.40, 20.15_
  - [ ] 14.2 Live gate B22 (testnet): verify Horizon asynchronous relay and status
    - Owner: Antigravity, with Kiro for fixture follow-up. Repository: `backend/`. File: `docs/integrations/stellar-providers.md` (relay section).
    - With a disposable testnet account and public fixtures only: `POST /transactions_async` responses for `PENDING`, `DUPLICATE` and `ERROR` (`txBAD_SEQ`), status by hash, and a sequence lookup including a failed transaction. Compare the captured shapes with Kiro's `horizon-only/` cases marked `unverified_relay`; any difference becomes a fixture update and, if the wire changes, a contract revision accepted by Codex and Antigravity.
    - Gates: testnet relay through the gateway (task 14.5) and testnet evidence (task 14.8).
    - Verify: captures recorded with transaction hashes; `node tools/stellar_fixtures/generate.mjs --check` and `validate-contract.mjs` pass after any update.
    - _Requirements: 16.6, 16.26, 16.41, 20.12, 26.13_
  - [ ] 14.3 Live gate B24: verify Owllet's existing Alchemy and Ankr credentials for Stellar
    - Owner: Antigravity, with the operator holding the keys. Repository: `backend/`. File: `docs/integrations/stellar-providers.md` (credential section).
    - In the deployment environment, without committing or logging keys: Alchemy Stellar enablement, compute-unit weights and `oldestLedger`; Ankr key placement on Horizon subpaths and on the Stellar RPC keyed path, whether the current plan (including the free tier) serves Stellar, credit weights, rate limits and shared cross-chain headroom. Size the outbound budget constants from the results.
    - Gates: pubnet enablement (task 14.9). A candidate that stays unverified is recorded as skipped, and the product owner accepts the resulting fallback order in the readiness record.
    - Verify: each credentialed capability recorded as verified or unavailable with date; budget constants updated by a code change if needed.
    - _Requirements: 20.1, 20.10, 20.11, 20.13, 20.17_
  - [ ] 14.4 Live gate B19 and B22 (production): verify the production deployment
    - Owner: Antigravity, with the operator. Repository: `backend/`. File: `docs/integrations/stellar-providers.md` (production section).
    - Production `REDIS_URL` service, startup check result, latency, command quota, replica count and deploy overlap; startup capability probes of every configured pubnet candidate; no pubnet transaction is submitted.
    - Gates: pubnet enablement (task 14.9). Until it closes, production `/submit` stays fail-closed and `stellarEnabled` stays false.
    - Verify: production findings recorded with date; capabilities report the expected candidates.
    - _Requirements: 16.37, 16.38, 16.39, 16.40, 20.12, 20.15_
  - [ ] 14.5 Integrate the app with the staging gateway on testnet
    - Owner: Codex. Repository: `fomowl_wallet/`. Files: `test/fixtures/stellar/contract-v1/` copy with `SOURCE.md` (backend commit); `integration_test/stellar_testnet_flow_test.dart` (disposable testnet wallet, public fixtures only).
    - Requires tasks 14.1 and 14.2.
    - Verify: contract fixture tests pass in both repositories; `flutter test integration_test/stellar_testnet_flow_test.dart -d <device>`.
    - _Requirements: 25.8, 26.6, 26.13_
  - [ ] 14.6 Run the full suites and refresh knowledge graphs
    - Owner: Codex and Antigravity, each in their repositories.
    - Verify: CORE; ADAPTER; `flutter analyze`; `flutter test --concurrency=2`; BACKEND with `cargo test --verbose --locked` and `cargo audit`; `graphify update .` in `fomowl_wallet/`.
    - _Requirements: 24.6, 25.7_
  - [ ] 14.7 Conduct the independent signing review
    - Owner: Kiro coordinates; reviewer named by the product owner (B9).
    - Verify: completed checklist from task 1.7 with no open findings, including the RUSTSEC-2026-0620 scope.
    - _Requirements: 26.15_
  - [ ] 14.8 Record testnet evidence
    - Owner: Codex, Antigravity and Kiro.
    - Activation, trustline add and remove, XLM and USDC sends, every memo type, muxed sends, unknown and unresolved reconciliation, restart, lock, wallet removal, maintenance and emergency shutdown. Evidence stored in `fomowl_wallet/docs/stellar/testnet-evidence.md`.
    - Requires task 14.2.
    - Verify: every R26.16 item has a transaction hash or screenshot reference.
    - _Requirements: 26.16_
  - [ ] 14.9 Prepare the mainnet readiness record
    - Owner: Kiro. File: `fomowl_wallet/docs/stellar/mainnet-readiness.md` (issuer sign-off, signing review result, testnet evidence, live gate results from tasks 14.1–14.4, accepted provider fallback order, rollback plan per repository, written product-owner approval).
    - Verify: record complete; `stellarEnabled` stays false until the product owner signs and tasks 14.3 and 14.4 are closed.
    - _Requirements: 25.7, 26.17, 26.18_

- [ ] 15. Final checkpoint
  - All gates in R26.14–26.18 satisfied. Ensure all tests pass, ask the user if questions arise.

## Notes

- Tasks marked `*` are optional property tests. Every other property test protects signing, funds, recovery or security and is required.
- Kiro's fixture and contract changes after task 3 require a versioned contract revision accepted by Codex and Antigravity.
- No task submits a pubnet transaction, accesses wallet secrets or commits provider keys.
- Offline implementation (tasks 4–13) runs against the validated fixtures and loopback or mocked providers only (R20.7). Live gates 14.1–14.4 (B19, B22, B24) are mandatory before the live functionality they name is enabled, and they never relax security, modularity, signing-review, issuer sign-off or mainnet-readiness gates.

## Task Dependency Graph

```json
{
  "waves": [
    { "id": 0, "tasks": ["1.1", "1.2", "2.1", "2.2", "2.3", "2.4", "2.5"] },
    { "id": 1, "tasks": ["1.3"] },
    { "id": 2, "tasks": ["1.4", "1.5", "1.6", "1.7"] },
    { "id": 3, "tasks": ["3"] },
    { "id": 4, "tasks": ["4.1", "4.23", "6.1", "6.5", "6.20", "7.12", "9.3", "9.5", "12.8"] },
    { "id": 5, "tasks": ["4.2", "4.4", "4.6", "6.2", "6.6", "6.7", "9.4", "9.6", "9.9", "9.11", "9.13", "10.1", "10.4", "10.7", "10.9", "10.14", "12.1"] },
    { "id": 6, "tasks": ["4.3", "4.5", "4.7", "4.8", "4.9", "4.10", "6.3", "6.4", "6.8", "6.9", "9.10", "9.12", "9.14", "9.15", "10.2", "10.3", "10.5", "10.6", "10.8", "10.10", "10.11", "10.12", "10.15", "11.3", "12.2"] },
    { "id": 7, "tasks": ["4.11", "4.13", "6.10", "6.11", "6.13", "6.15", "6.16", "6.18", "7.1", "10.13", "11.4", "11.8"] },
    { "id": 8, "tasks": ["4.12", "4.14", "4.15", "6.12", "6.14", "6.17", "6.19", "6.21", "6.22", "7.2", "7.3", "7.6", "7.7", "7.9", "11.5", "11.6", "11.7", "11.9"] },
    { "id": 9, "tasks": ["4.16", "4.17", "4.18", "4.21", "7.4", "7.8", "7.10", "11.13"] },
    { "id": 10, "tasks": ["4.19", "7.5", "7.11"] },
    { "id": 11, "tasks": ["4.20", "8"] },
    { "id": 12, "tasks": ["4.22"] },
    { "id": 13, "tasks": ["5"] },
    { "id": 14, "tasks": ["9.1"] },
    { "id": 15, "tasks": ["9.2"] },
    { "id": 16, "tasks": ["9.7", "11.1", "11.10"] },
    { "id": 17, "tasks": ["9.8", "11.2", "11.11", "11.12", "12.3"] },
    { "id": 18, "tasks": ["12.4", "12.5", "12.6"] },
    { "id": 19, "tasks": ["12.7"] },
    { "id": 20, "tasks": ["13"] },
    { "id": 21, "tasks": ["14.1", "14.2", "14.3", "14.4", "14.7"] },
    { "id": 22, "tasks": ["14.5"] },
    { "id": 23, "tasks": ["14.6"] },
    { "id": 24, "tasks": ["14.8"] },
    { "id": 25, "tasks": ["14.9"] },
    { "id": 26, "tasks": ["15"] }
  ]
}
```
