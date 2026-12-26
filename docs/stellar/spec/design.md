# Design Document: Stellar Native Integration

## Overview

This design adds native Stellar to Owllet across three repositories. Stellar_Core, the Stellar capability of the shared Rust core (`owllet-core`), gains derivation, StrKey, memo and amount rules, transaction construction, hashing, verification, a typed signer, a signing session and vault custody. Its files follow the core's existing naming (`accounts/{chain}.rs`, `transactions/{chain}_{aspect}.rs`, `signing/{chain}.rs`, `{chain}_session.rs`, `{chain}_vault.rs`). The Flutter app (`fomowl_wallet/`) gains Stellar services grouped by responsibility, dedicated storage, discovery integration, a submission journal and presentation. The backend (`backend/`) gains a Stellar gateway with thin handlers over focused services that verify envelopes, coordinate submissions across replicas and read configurable providers. The gateway never builds, alters or signs user transactions.

The design implements requirements.md Revision 9. References use the form `R16.14` (Requirement 16, criterion 14).

Revision 2 of this design (2026-12-26) incorporated Codex's design review (`fomowl_wallet/docs/stellar/design-review.md`), Antigravity's backend investigation and its Addendum 1 (`backend/docs/stellar/backend-investigation.md`), and the product owner's modularity rule. Revision 3 applies the product owner's decisions D8, D17–D20, aligns core file names with `owllet-core` conventions, and simplifies production configuration to match Solana and TRON. The change log at the end lists every change.

### Key decisions

| ID | Decision | Rationale | Requirements |
| --- | --- | --- | --- |
| KD1 | Stellar_Core uses its own modules named like the Bitcoin and Solana ones (`accounts/stellar*.rs`, `transactions/stellar*.rs`, `signing/stellar.rs`, `stellar_session.rs`, `stellar_vault.rs`) instead of extending `AccountFamily` | `AccountFamily` is an exhaustive public enum. The Bitcoin precedent keeps EVM, Solana and TRON signing untouched, and flat `{chain}_{aspect}` files match the core's layout | R3, B1 |
| KD2 | The device builds every transaction from a typed intent; the gateway only relays | A compromised backend cannot introduce operations, destinations or memos | R15.1, R19.11 |
| KD3 | Ed25519 signs the 32-byte Transaction_Hash = SHA-256(XDR(TransactionSignaturePayload)) | Stellar protocol rule | R15.17–15.20, R1.9 |
| KD4 | The gateway re-verifies envelopes as defense in depth. Independent codec validation comes only from Kiro's fixtures generated with a non-Rust Stellar implementation | If core and backend both use `stellar-xdr`, the gateway check is a second consumer of the same codec, not an independent implementation (design review, Kiro row) | R16.22, R26.3 |
| KD5 | Exactly one operation per transaction, no operation source, finite time bounds and no other preconditions, enforced in both core and gateway | Exhaustive verification; no ambiguity | R15.2, R15.3, R15.11, R19.13 |
| KD6 | Envelope inertness and outcome finality are separate. Inertness (can these bytes still execute?) releases the Source_Lock. Finality (what happened?) needs positive evidence | A later authorization failure does not prove an earlier attempt failed (design review 3) | R16.5, R16.9, R16.12, R16.35 |
| KD7 | Stellar data lives in dedicated stores; nothing enters legacy maps, keys or catalogs | Older builds decode unknown families as EVM | R4.8, R22.9, R22.10 |
| KD8 | Wallet Stellar routes live under `/api/blockchain/networks/{networkKey}/stellar/v1/` | Existing generic routes call Bitcoin handlers for every key (`networks.rs` 1464–1483, confirmed by Antigravity) | R19.1, B15 |
| KD9 | Stellar endpoints are derived from the existing `ALCHEMY_API_KEY` (Stellar RPC) and `ANKR_API_KEY` (Horizon), the way `routes/blockchain/helpers.rs` derives EVM endpoints, with SDF public endpoints as the final fallback. Routing is fixed in code. No Stellar key, account or environment variable is required | Corrected D8; EVM candidate-list precedent (Alchemy → Chainstack → Ankr → public) | R20.1, R20.10–20.16 |
| KD10 | Recovery guarantees currently existing accounts; merged-account history is best effort | D16 | R18.19–18.23 |
| KD11 | Removed indexes live in a persistent, seed-group-scoped Discovery_Exclusion set, outside Stellar modules, and every discovery save re-checks state under the wallet lock | Checkpoint `added` lists are deleted when a scan completes; late replies can race removal (design review 1) | R18.24–18.34 |
| KD12 | Every u64 and every amount crosses FFI and JSON as a decimal string | Dart `int` is signed 64-bit | R11.7, R13.1, R19.10 |
| KD13 | Submissions are coordinated by a short, owner-checked Submission_Lease. It reuses the existing `REDIS_URL` connection manager when configured and verified at startup. It runs in process only for a verified single-process deployment; in a replicated or unverified topology without a working shared store, `/submit` refuses new relays with `STELLAR_COORDINATION_UNAVAILABLE` while reconciliation continues (design revision 5). Only stable outcomes are cached. All other Stellar backend code also reuses the shared HTTP client, Redis manager, runtime config, metrics registry, Sentry and wallet-session authentication | Corrected D20. Funds safety rests on relaying only byte-identical, verified envelopes, which execute at most once on the ledger; the lease reduces duplicate relays and ambiguous responses (design review 2, Addendum 1 §2) | R16.25, R16.37–R16.40 |
| KD14 | Account responses are complete or `unavailable` in Shared_Contract v1 (Option A). The app shows last-known values marked stale, never zeros | Avoids misreading missing fields; matches R19.22, R19.23 | R19.22, R19.23 |
| KD15 | Every handwritten production module has one responsibility; existing large files only register, dispatch or delegate; new files over 300 lines get a cohesion review | Product owner modularity rule | R25.10–25.15 |
| KD16 | Signing goes through a typed `StellarSigner` interface; gateway signature checks take an explicit authorized-signer list | Keeps the design open to signer rotation and other authorization mechanisms without implementing them now | R3.11 |
| KD17 | Rollout uses three runtime fields (`stellarEnabled`, `stellarTestnetEnabled`, `stellarEmergencyShutdown`), no percentage stages and no Stellar build audience | Product owner: Solana and TRON operational simplicity while keeping a default-off switch, an internal-only testnet and a hard stop | R22.1, R22.2, R22.8, R22.11 |

### Out of scope for this phase

Sponsored reserves, fee bumps and gas sponsorship, path payments, DEX offers, swaps, bridges, cash-in and cash-out, Soroban, smart accounts and contract accounts, post-quantum algorithms, dApp connectivity, claimable-balance claims, AccountMerge, signer management, S-secret import and payments to asset issuers (R23, R24). Extension points are listed at the end.

## Modularity principles

These rules apply to all three repositories (R25.10–25.15).

| Principle | Rule in this design |
| --- | --- |
| One responsibility per handwritten module | Each file in the folder structures below has a one-line responsibility and a "must not contain" note where confusion is likely |
| 300-line review trigger | New handwritten production files over 300 lines need a cohesion review. The result is recorded in the exception register below. Generated code (FRB output, `stellar-xdr`), fixtures, translations and pre-existing file length are excluded |
| Functional organization | Flutter services are grouped by account, discovery, assets, transfers, submission, history and network. Backend services are grouped by protocol, provider, account, history, submission and policy |
| Existing large files delegate | `wallet_service.dart` (2,216 lines), `storage_service.dart`, `blockchain_service.dart`, `networks.rs`, `middleware.rs` and `observability.rs` get registration, dispatch or delegation edits only |
| No catch-all files | No `helpers`, `utils` or `common` files are added. Shared logic gets a name that states its responsibility |
| Layer separation | Presentation (widgets, view models), business rules (pure policy modules), persistence (stores), networking (transport, endpoint clients), serialization (codecs) and cryptography (Rust core) live in separate modules |
| Thin backend handlers | Handlers parse, authorize, call one service and map the result. No provider I/O, XDR parsing, cache logic or reconciliation rules in handlers |
| Focused bridge | `rust/src/api/stellar_*.rs` converts DTOs, holds opaque handles and maps typed errors. No transaction building, balance math or policy |
| Testable boundaries | Pure modules take value types and return value types. I/O modules take injected interfaces. Every property in this document targets a pure module or a model with injected fakes |
| No speculative fragmentation | Cohesive code stays together. For example, StrKey encoding and decoding share one file; the memo type, parser and display rules share one file |

### Enforcement

- A CI report (`tools/module_size_report` in each repository, proposed) lists new handwritten files over 300 lines, excluding generated paths, fixtures and `.arb` files. It fails until an exception-register entry exists (R25.11, R25.12).
- A Dart import-boundary check fails if files under `lib/screens/wallet/stellar/` import `lib/services/stellar/network/`, `lib/src/rust/` or storage modules directly. Widgets talk to view models only (R25.13).
- A filename check flags new files named `*helper*`, `*helpers*`, `*util*`, `*utils*` or `*common*` in Stellar paths (R25.15).
- Pull requests that touch an existing large file list the delegation edits in the description (R25.14).

### Exception register

No exceptions are approved yet. These files are expected to approach the trigger and have a planned split:

| File (proposed) | Risk | Planned handling |
| --- | --- | --- |
| `owllet-core/src/transactions/stellar_verify.rs` | Field-by-field comparison for three operation types | Split operation comparisons into `stellar_verify_operation.rs` if over 300 lines |
| `fomowl_wallet/lib/services/stellar/submission/journal_state_machine.dart` | Many transitions | Keep transitions in one table-driven file (cohesive); split evidence classification into `submission_evidence.dart` |
| `backend/src/services/stellar/horizon_adapter.rs` | Several Horizon resources | Split sequence scan into `sequence_lookup.rs` (already planned) |
| `backend/src/services/stellar/envelope_verify.rs` | Decode, shape, hash, signature | Cohesive single pipeline; record a justification if it exceeds 300 lines |

## Architecture

### Component view

```mermaid
flowchart LR
  subgraph App["Owllet_App (fomowl_wallet/)"]
    subgraph Pres["Presentation"]
      SCR["screens/wallet/stellar/*<br/>screens, widgets"]
      VM["view models"]
    end
    subgraph Svc["lib/services/stellar/"]
      ACC["account/"]
      DISC["discovery/"]
      AST["assets/"]
      TRF["transfers/"]
      SUB["submission/"]
      HIS["history/"]
      NET["network/"]
      CRY["crypto/ (FRB facade)"]
    end
    XDISC["lib/services/discovery/<br/>exclusions, save guard (cross-chain)"]
    LEG["Existing services<br/>(delegate only)"]
    FRB["rust/src/api/stellar_*.rs<br/>DTOs, handles, errors"]
    subgraph Core["Stellar_Core (owllet-core)"]
      CDER["accounts/stellar.rs, stellar_strkey.rs"]
      CTX["transactions/stellar.rs, stellar_memo.rs, stellar_amount.rs,<br/>stellar_payload.rs, stellar_envelope.rs, stellar_verify.rs"]
      CSIG["signing/stellar.rs (StellarSigner)"]
      CSES["stellar_session.rs"]
      CVLT["stellar_vault.rs"]
    end
  end
  subgraph GW["Stellar_Gateway (backend/)"]
    MW["middleware.rs, observability.rs<br/>(delegate to Stellar policy)"]
    RT["routes/blockchain/stellar/<br/>thin handlers, auth, DTOs, errors"]
    SV["services/stellar/<br/>protocol, provider, account, history,<br/>submission, policy"]
    RD["Existing Redis, optional<br/>(lease, caches, limits when verified)"]
  end
  PRV["Public_Providers (D8)<br/>Alchemy Stellar RPC and Ankr Horizon via existing keys,<br/>SDF public endpoints as fallback"]
  SCR --> VM --> Svc
  LEG --> Svc
  LEG --> XDISC
  DISC --> XDISC
  CRY --> FRB --> Core
  NET -- "HTTPS + wallet session" --> MW --> RT --> SV
  SV --> RD
  SV --> PRV
```

### Trust boundaries

```mermaid
flowchart TB
  subgraph TB1["1. Rust custody: secrets"]
    K["Ed25519 keys inside StellarSigningSession"]
  end
  subgraph TB2["2. Device host: public data, encrypted records, signed envelopes"]
    D["Dart services, journal, UI"]
  end
  subgraph TB3["3. Owllet backend: public data only"]
    G["Stellar_Gateway, Redis"]
  end
  subgraph TB4["4. Untrusted: providers and network"]
    P["RPC, Horizon, indexers"]
  end
  K -- "opaque handles, hashes, signed envelopes" --> D
  D -- "public addresses, signed envelopes" --> G
  G -- "public queries, envelope relay" --> P
```

Secrets leave boundary 1 only through the separate recovery export (R3.10). Signed envelopes are bearer instruments until `maxTime` (B12), so boundary 2 keeps them in secure storage and boundary 3 never logs them (R19.21).

## Repository folder structure and ownership

Paths marked "existing" were verified on 2026-12-26. All other paths are proposed. Each file has exactly one writer (R25.4).

### owllet-core (Codex): Stellar_Core

The layout follows the existing `owllet-core` conventions verified in the repository. Chain modules are flat files, not subdirectories: `accounts/bitcoin.rs` holds `BitcoinNetwork` and address rules, `accounts/bitcoin_account.rs` the HD account, `transactions/bitcoin_psbt.rs`, `bitcoin_signing.rs` and `solana_wire.rs` the aspect-specific transaction code, `signing/solana.rs` the chain signing primitive, and `bitcoin_session.rs` and `bitcoin_vault.rs` the custody modules at the crate root. Each module is declared in its parent `mod.rs` behind `#[cfg(feature = "...")]`, and shared primitive layers are features named after the primitive (`secp256k1`).

```text
owllet-core/
├── Cargo.toml                      existing: add `ed25519` and `stellar` features (see Rust dependency configuration)
├── src/
│   ├── lib.rs                      existing: feature-gated exports for stellar_session and stellar_vault
│   ├── accounts/
│   │   ├── mod.rs                  existing: `#[cfg(feature = "stellar")] pub mod stellar; pub mod stellar_strkey;`
│   │   ├── stellar.rs              StellarNetwork, passphrases, Network_ID, derive_stellar_account_from_seed
│   │   ├── stellar_strkey.rs       G and M encode/decode, CRC16-XModem
│   │   └── derivation/
│   │       ├── mod.rs              existing: gate slip10 on `ed25519` instead of `solana`
│   │       └── slip10.rs           existing, unchanged
│   ├── transactions/
│   │   ├── mod.rs                  existing: `#[cfg(feature = "stellar")]` declarations below
│   │   ├── stellar.rs              StellarAsset, StellarTransactionIntent, intent validation, builder
│   │   ├── stellar_memo.rs         StellarMemo type, parse, display
│   │   ├── stellar_amount.rs       decimal string <-> stroops
│   │   ├── stellar_payload.rs      Signature_Payload, Transaction_Hash
│   │   ├── stellar_envelope.rs     envelope encode/decode, Decorated_Signature attach
│   │   └── stellar_verify.rs       decoded envelope vs intent comparison, StellarMismatch
│   ├── signing/
│   │   ├── mod.rs                  existing: `#[cfg(feature = "stellar")] pub mod stellar;`
│   │   └── stellar.rs              SignerKey, StellarSigner trait, Ed25519 hash signer
│   ├── stellar_session.rs          StellarSigningSession, opaque handles, sign flow
│   └── stellar_vault.rs            seal, open, explicit export
└── tests/
    ├── stellar_vectors.rs          SEP-0005 and MetaMask cross-check
    ├── stellar_properties.rs       proptest properties
    └── stellar_negative.rs         Kiro negative fixtures
```

Errors follow the core's existing styles: derivation and parsing functions return `Result<_, String>` like `accounts/solana.rs`; custody returns a typed error enum like `VaultError` in `vault.rs`; the verifier returns the typed `StellarMismatch` so the bridge can name the mismatched field (R15.13).

### fomowl_wallet (Codex)

```text
fomowl_wallet/
├── rust/
│   ├── Cargo.toml                  existing: new core tag, `stellar` feature
│   └── src/api/
│       ├── mod.rs                  existing: register modules
│       ├── stellar_account.rs      derivation and StrKey DTO conversion
│       ├── stellar_vault.rs        seal/open/export DTO conversion, wrapping keys
│       ├── stellar_signing_account.rs  opaque signer handle wrapper
│       └── stellar_transaction.rs  intent DTO -> core intent, sign call, signed DTO, StellarMismatch -> error DTO
├── lib/
│   ├── models/stellar/             value types (no I/O): account_state, ledger_params, asset,
│   │                               destination, memo_input, intent, journal_entry, history_item
│   ├── models/chain.dart           existing: ChainFamily.stellar, explicit codec
│   ├── models/wallet_account.dart  existing: ignore and never write `stellar` keys
│   ├── services/
│   │   ├── discovery/              cross-chain, not Stellar-specific
│   │   │   ├── discovery_exclusion_store.dart   persistent Discovery_Exclusion
│   │   │   └── discovery_save_guard.dart        re-check under wallet lock before save
│   │   └── stellar/
│   │       ├── crypto/
│   │       │   └── stellar_native_crypto.dart   interface + FRB implementation
│   │       ├── account/
│   │       │   ├── stellar_account_store.dart   manifest + vault records (secure storage)
│   │       │   ├── stellar_public_store.dart    G-address + Policy_Admission_Record
│   │       │   ├── stellar_provisioning_service.dart
│   │       │   ├── stellar_rollout_policy.dart  pure admission rule
│   │       │   ├── stellar_admission_service.dart  reads policy/capabilities, writes records
│   │       │   ├── stellar_activation.dart      pure Activation_State
│   │       │   └── stellar_reserves.dart        pure reserve and spendability math
│   │       ├── discovery/
│   │       │   ├── stellar_index_evidence.dart  pure per-index evaluation
│   │       │   ├── stellar_discovery_probe.dart activity API calls, no saving
│   │       │   ├── stellar_catch_up_scan.dart   orchestration of catch-up and re-checks
│   │       │   └── stellar_discovery_record_store.dart
│   │       ├── assets/
│   │       │   ├── stellar_pinned_assets.dart   Pinned_Issuer constants
│   │       │   ├── stellar_asset_verification.dart  pure Verified_Asset rule
│   │       │   └── stellar_trustline_policy.dart    pure receive/add/remove predicates
│   │       ├── transfers/
│   │       │   ├── stellar_operation_selector.dart  pure
│   │       │   ├── stellar_memo_policy.dart     pure source merge + SEP-29 gate
│   │       │   ├── stellar_send_gate.dart       pure block reasons
│   │       │   ├── stellar_fee_policy.dart      pure fee selection
│   │       │   ├── stellar_intent_service.dart  intent lifecycle orchestration
│   │       │   └── stellar_signing_coordinator.dart  auth + vault open + sign + close
│   │       ├── submission/
│   │       │   ├── source_lock.dart             per-(network, source) mutex + persistent rule
│   │       │   ├── journal_state_machine.dart   pure transitions
│   │       │   ├── submission_evidence.dart     pure evidence classification (finality, inertness)
│   │       │   ├── journal_store.dart           secure-storage persistence, bounds, read-back
│   │       │   ├── journal_codec.dart           JSON <-> entries, compaction
│   │       │   ├── relay_scheduler.dart         retry and polling timers
│   │       │   ├── reconciliation_service.dart  applies observations to the state machine
│   │       │   └── duplicate_intent_policy.dart pure
│   │       ├── history/
│   │       │   ├── stellar_history_service.dart paging
│   │       │   └── stellar_history_merge.dart   pure journal + history merge
│   │       └── network/
│   │           ├── stellar_http_transport.dart  auth header, budgets, coalescing, Retry-After
│   │           ├── stellar_error_mapper.dart    v1 error envelope and legacy 429/503 bodies
│   │           ├── codecs/                      one codec per resource (ledger, account, destination,
│   │           │                                activity, history, submit, status, sequence)
│   │           └── endpoints/                   one client per resource group (meta, account,
│   │                                            destination, activity, history, submission, status)
│   ├── screens/wallet/stellar/
│   │   ├── receive/                screen + view model
│   │   ├── usdc_setup/             screen + view model
│   │   ├── send/                   destination, amount, memo steps + view model
│   │   ├── review/                 review and confirmation + view model
│   │   ├── history/                list, detail + view model
│   │   ├── needs_review/           unresolved entries + view model
│   │   └── widgets/                stellar_ltr_text, address_chunks, network_badge, reserve_breakdown,
│   │                               memo_display, block_reason_banner
│   ├── services/wallet_service.dart        existing: delegate discovery evidence and save guard
│   ├── services/storage_service.dart       existing: delegate exclusions and Stellar cleanup on removal
│   ├── services/blockchain_service.dart    existing: dispatch ChainFamily.stellar to Stellar views
│   ├── services/runtime_config_service.dart  existing: parse Stellar policy fields
│   └── l10n/app_*.arb                      existing: Stellar strings
├── test/stellar/                   mirrors lib/services/stellar/ layout
└── docs/stellar/spec/              version-controlled copy of this spec (R25.3)
```

Existing large services delegate. `WalletService._discoverSeedAccounts` gains two calls: `StellarIndexEvidence.evaluate(...)` through a combined evaluator, and `DiscoverySaveGuard.saveIfStillPermitted(...)` around the existing `_saveDerivedWalletMaterial`. Stellar rules do not move into `wallet_service.dart`.

### backend (Antigravity)

This layout reconciles the Kiro draft with Antigravity's Addendum 1 §1.1. Antigravity's module names are adopted. Two changes are added: sequence lookup and the lease store get their own files, and maintenance path policy gets a pure module that `middleware.rs` calls.

```text
backend/
├── Cargo.toml                         existing: stellar-xdr (see dependency configuration)
├── docs/contracts/stellar/v1/         authoritative Shared_Contract: README, openapi.yaml, errors.md,
│                                      freshness.md, maintenance.md, fixtures/
├── docs/integrations/stellar-providers.md
└── src/
    ├── main.rs                        existing: install Stellar metrics only
    ├── middleware.rs                  existing: call stellar maintenance_policy; add redaction keys
    ├── observability.rs               existing: add S-StrKey and envelope scrub patterns
    ├── services/runtime_config.rs     existing: Stellar FeaturePolicy fields
    ├── routes/blockchain/
    │   ├── mod.rs                     existing: declare `stellar`
    │   ├── networks.rs                existing: mount `/{networkKey}/stellar/v1` only
    │   └── stellar/
    │       ├── mod.rs                 scope registration, JsonConfig limits and error handler
    │       ├── auth.rs                EVM identity normalization + authorize_wallet_request wrapper
    │       ├── secret_guard.rs        secret-material rejection on request bodies
    │       ├── maintenance_policy.rs  pure (mode, flags, method, path) -> decision
    │       ├── errors.rs              stellar.wallet.v1 error envelope and HTTP mapping
    │       ├── dto.rs                 request and response DTOs (serde, deny_unknown_fields)
    │       ├── handlers_meta.rs       capabilities, ledger, fees, assets
    │       ├── handlers_account.rs    account, account-sequence, destination, activity
    │       ├── handlers_history.rs    history
    │       ├── handlers_submit.rs     submit
    │       └── handlers_status.rs     transaction, sequence-lookup
    └── services/stellar/
        ├── mod.rs                     exports only
        ├── network.rs                 StellarNetwork, passphrases, Network_ID, from_merchant_key
        ├── strkey.rs                  G/M/S decoding, secret detection
        ├── envelope_verify.rs         pure decode, shape, hash, signature (no I/O)
        ├── config.rs                  env parsing: URL overrides with public defaults, budget
        ├── transport.rs               bounded HTTP (Semaphore 8, 4 MiB, 10 s)
        ├── provider.rs                StellarDataProvider trait, fixed routing (Horizon, optional RPC), read failover
        ├── rpc_adapter.rs             Stellar RPC JSON-RPC translation
        ├── horizon_adapter.rs         Horizon REST translation; builds every URL from the validated base, never from HAL `_links`
        ├── account_service.rs         account, account-sequence, destination, activity assembly
        ├── history_service.rs         history normalization, coverage, memo preservation
        ├── submit_lease.rs            LeaseStore trait, Redis and process stores, startup check
        ├── submit_coordinator.rs      lease protocol, single-target relay, outcome classification
        ├── status_reconciler.rs       hash status normalization with coverage
        ├── sequence_lookup.rs         bounded (account, sequence) scan
        ├── assets.rs                  approved asset list
        ├── cache.rs                   L1 + Redis L2 for ledger, fees, assets, capabilities
        ├── rate_limit.rs              per-wallet buckets
        ├── provider_budget.rs         outbound token bucket per Public_Provider
        └── metrics.rs                 fixed-label counters
```

### Kiro (independent validation)

```text
fomowl_wallet/test/fixtures/stellar/acceptance/   independent fixtures (JSON)
backend/tests/fixtures/stellar/acceptance/        same fixtures for gateway tests
fomowl_wallet/tools/stellar_fixtures/             generator using a pinned non-Rust SDK
                                                  (@stellar/stellar-sdk 17.5.0), with PROVENANCE.md
fomowl_wallet/docs/stellar/signing-review-checklist.md
```

Fixture generation never imports production code. `PROVENANCE.md` records the SDK name, version, lockfile hash and generation date. Codex and Antigravity read fixtures but do not edit them.

## Components and Interfaces

| Component | Owner | Interface | Consumers |
| --- | --- | --- | --- |
| `accounts::stellar`, `accounts::stellar_strkey` | Codex | `StellarNetwork`, `derive_stellar_account_from_seed(seed, index)`, G/M encode and decode | Vault, transactions, bridge |
| `transactions::stellar_memo`, `stellar_amount` | Codex | Pure parse and display | Builder, bridge |
| `transactions::stellar`, `stellar_payload`, `stellar_envelope`, `stellar_verify` | Codex | `validate_stellar_intent`, `build_stellar_transaction`, `stellar_signature_payload`, `stellar_transaction_hash`, `encode_stellar_envelope`, `decode_stellar_envelope`, `verify_stellar_envelope` | Session |
| `signing::stellar` (`StellarSigner`) | Codex | `signer_key()`, `sign_hash(&[u8; 32])` | Session |
| `StellarSigningSession`, vault | Codex | `sign_transaction(handle, intent, refreshed_sequence, ledger_close_time)`, `seal`, `open`, `export` | Bridge |
| Bridge `stellar_*.rs` | Codex | String DTOs, opaque handles, typed errors | Dart crypto facade |
| `StellarNativeCrypto` | Codex | Mockable Dart interface | Provisioning, signing coordinator, discovery probe |
| Account stores, provisioning, admission | Codex | `ensureWallet`, `isAdmitted`, `publicAddress` | Shell, UI, discovery |
| Pure policies (activation, reserves, assets, trustline, operation selector, memo policy, send gate, fee, duplicate intent, index evidence, journal state machine, history merge) | Codex | Value types in, value types out | Services, view models |
| `DiscoveryExclusionStore`, `DiscoverySaveGuard` | Codex | `add`, `remove`, `contains`, `saveIfStillPermitted` | `WalletService`, `StorageService`, Stellar catch-up |
| Network transport and endpoint clients | Codex | One method per Shared_Contract operation | Services |
| Submission journal, scheduler, reconciliation | Codex | `record`, `transition`, `schedule`, `reconcile` | Intent service, history, removal |
| View models | Codex | `ChangeNotifier` state for each screen (the app uses `package:provider`) | Screens |
| Gateway handlers | Antigravity | HTTP Shared_Contract v1 | App |
| `envelope_verify` | Antigravity | `verify_submission(network, bytes, expected_hash, authorized_signers) -> VerifiedEnvelope` | Submit handler |
| `submit_coordinator`, `submit_lease` | Antigravity | `submit(VerifiedEnvelope) -> SubmitOutcome`; `acquire`, `complete`, `release` | Submit handler |
| `StellarDataProvider` and adapters | Antigravity | Capability-based async trait | Account, history, submission, status services |
| `maintenance_policy` | Antigravity | `decide(mode, stellar_enabled, transfers_enabled, method, path) -> Decision` | `middleware.rs` |

## Data Models

| Model | Layer | Fields | Notes |
| --- | --- | --- | --- |
| `StellarNetwork` | Core, Dart, backend | `pubnet`, `testnet` | Passphrase and Network_ID derived |
| `StellarAccountId` | Core | 32-byte Ed25519 key | Displayed as G-address |
| `StellarDestination` | Core, Dart | `Account(G)` or `Muxed{base, id}` | Dart keeps `id` as a decimal string |
| `StellarMemo` | Core, Dart | `None`, `Text(≤28 bytes)`, `Id(u64)`, `Hash(32)`, `Return(32)` | Dart `MemoInput` adds its origin source |
| `StellarAsset` | Core, Dart | `native` or `{code, issuer}` | 1–4 or 5–12 character codes |
| `StellarTransactionIntent` | Core | See Rust API | One operation |
| `SignerKey` | Core, backend | `Ed25519([u8; 32])` in MVP | Enum leaves room for other signer kinds (KD16) |
| `StellarAccountState` | Dart | `completeness`, `observedLedger`, sequence, counts, balances, signers, thresholds | `completeness` is `complete` or `unavailable` (KD14) |
| `SequenceObservation` | Dart, backend | `sequence`, `ledger`, `closeTime`, `coherent` | `coherent` only when the sequence and the ledger come from one RPC read or from a Horizon account read paired with its latest-ingested ledger (B22) |
| `CachedValue<T>` | Dart | `value`, `observedAt`, `observedLedger`, `stale` | Last-known values for display |
| `ActivationState`, `SpendabilityState` | Dart | Requirements 5 and 7 | Computed |
| `JournalEntry` (active) | Dart | Envelope bytes, hash, Intent_ID, network, source, sequence, maxTime, summary, state, attempts | Secure storage |
| `RelayAttempt` | Dart | `n`, `startedAt`, `outcome` (`null` until known) | `null` after restart means Uncertain_Relay |
| `TerminalRecord` | Dart | Hash, sequence, summary, outcome, `terminalAt` | No envelope bytes (R16.36) |
| `PolicyAdmissionRecord` | Dart | Network key, `admittedAt`, `policyStage` | Public store |
| `DiscoveryExclusionSet` | Dart | Seed group, indexes | SharedPreferences |
| `StellarDiscoveryRecord` | Dart | `lastStellarScanAt`, `recheck`, `coverageLimited` | SharedPreferences |
| `SubmissionLease` | Backend | `state` (`in_flight`, `accepted`, `stable_rejected`), `owner`, `startedAt`, result | Redis key per network and hash when the shared store is verified; in-process map otherwise |

## Rust shared-core Stellar architecture

### Dependency configuration

The design review and Antigravity's Addendum 1 §9 both found that `stellar-xdr` 30.0.0 has no `curr` feature. The crates.io metadata, retrieved 2026-12-26, lists `std` (which enables `alloc` and `sha2`), `alloc` (which pulls `stellar-strkey`, `hex`, `escape-bytes` and `ethnum`), `base64`, `serde` and others, with `default = ["std"]` and `rust_version = 1.87.0`.

`owllet-core/src/accounts/derivation/mod.rs` gates `slip10` and its re-export on `feature = "solana"`. The `solana` feature is what brings in `hmac` and `sha2`. Stellar needs SLIP-10 without Solana, so the gate moves to a shared primitive feature. The core already names its shared primitive layer after the primitive (`secp256k1 = ["dep:bip32", "dep:secp256k1"]`, commented "Shared primitive layer for EVM and TRON"), so the new feature is `ed25519`.

```toml
# owllet-core Cargo.toml (proposed, after B6 review)
[features]
# Shared primitive layer for Solana and Stellar.
ed25519 = ["dep:hmac", "dep:sha2"]
solana  = ["ed25519", "dep:bs58", "dep:solana-keypair", "dep:solana-signer", "dep:base64", "dep:bincode",
           "dep:serde", "dep:serde_json", "dep:solana-hash", "dep:solana-instruction", "dep:solana-message",
           "dep:solana-pubkey", "dep:solana-signature", "dep:solana-transaction"]
stellar = ["ed25519", "dep:ed25519-dalek", "dep:stellar-xdr"]

[dependencies]
ed25519-dalek = { version = "2.2.0", optional = true }           # today a dev-dependency only
stellar-xdr  = { version = "=30.0.0", default-features = false, features = ["std"], optional = true }
```

`derivation/mod.rs` changes `#[cfg(feature = "solana")]` to `#[cfg(feature = "ed25519")]` on both the module and the re-export. Solana behavior does not change because `solana` enables `ed25519`. `accounts/mod.rs`, `transactions/mod.rs` and `signing/mod.rs` declare the Stellar modules under `#[cfg(feature = "stellar")]`, like the existing chain declarations. `lib.rs` exports `stellar_session` under `#[cfg(all(feature = "stellar", feature = "signing-session"))]` and `stellar_vault` under `#[cfg(all(feature = "stellar", feature = "vault"))]`, matching the `bitcoin_session` and `bitcoin_vault` gates and independent of the existing `any(evm, solana, tron)` gates.

If the B6 review rejects `stellar-xdr` (license, supply chain, binary size or the Rust 1.87 minimum), Option B hand-writes XDR for the one envelope type and three operation types behind the same module boundaries.

Required build matrix (added to the core's existing feature CI):

| Configuration | Purpose |
| --- | --- |
| `--no-default-features --features stellar` | Stellar without Solana |
| `--no-default-features --features stellar,signing-session,vault` | Stellar custody alone |
| `--no-default-features --features solana` | Solana unchanged after the gate move |
| `--no-default-features --features stellar,solana` | Shared `ed25519` layer |
| `--no-default-features --features ed25519` | Primitive layer alone |
| default | Existing adapter API unchanged |
| `bitcoin,signing-session,vault,stellar` | The app's planned configuration |
| `--all-features` | Existing CI |

Pre-pin checks: `cargo tree -e features` and `cargo metadata` license review, the dependency inventory regenerated with `python scripts/package_internal_core.py --inventory-only` (existing core AGENTS.md), a binary-size comparison of the Android release library, and a minimum-toolchain check against the app's CI toolchain. The core version becomes `0.3.0` (R25.9, B2).

### Public API (proposed)

```rust
// accounts/stellar.rs  (BitcoinNetwork lives in accounts/bitcoin.rs; StellarNetwork follows it)
pub enum StellarNetwork { Pubnet, Testnet }
impl StellarNetwork {
    pub fn passphrase(self) -> &'static str;
    pub fn network_id(self) -> [u8; 32];                              // SHA-256(passphrase)
    pub fn from_passphrase(p: &str) -> Result<Self, String>;          // only the two constants (R1.2)
}
pub fn derive_stellar_account_from_seed(seed: &[u8], index: u32) -> Result<StellarAccountId, String>;

// accounts/stellar_strkey.rs
pub fn encode_stellar_account_id(id: &StellarAccountId) -> String;
pub fn decode_stellar_account_id(s: &str) -> Result<StellarAccountId, String>;
pub fn encode_stellar_muxed_account(base: &StellarAccountId, id: u64) -> String;
pub fn decode_stellar_destination(s: &str) -> Result<StellarDestination, String>;

// transactions/stellar_memo.rs, transactions/stellar_amount.rs
pub fn parse_stellar_memo(kind: StellarMemoType, value: &str) -> Result<StellarMemo, String>;
pub fn display_stellar_memo(memo: &StellarMemo) -> String;
pub fn parse_stellar_amount(decimal: &str) -> Result<i64, String>;
pub fn format_stellar_amount(stroops: i64) -> String;

// transactions/stellar.rs
pub enum StellarOperationIntent {
    CreateAccount { destination: StellarAccountId, starting_balance: i64 },
    Payment { destination: StellarDestination, asset: StellarAsset, amount: i64 },
    ChangeTrust { asset: StellarAsset, limit: i64 },                  // 0 = remove
}
pub struct StellarTransactionIntent {
    pub network: StellarNetwork, pub source: StellarAccountId, pub sequence: i64,
    pub fee_per_operation: u32, pub confirmed_max_fee: u32, pub max_time: u64,
    pub memo: StellarMemo, pub operation: StellarOperationIntent,
}
pub fn validate_stellar_intent(i: &StellarTransactionIntent, refreshed_sequence: i64, ledger_close_time: u64)
    -> Result<(), String>;
pub fn build_stellar_transaction(i: &StellarTransactionIntent) -> Result<Transaction, String>;

// transactions/stellar_payload.rs, stellar_envelope.rs, stellar_verify.rs
pub fn stellar_signature_payload(network: StellarNetwork, tx: &Transaction) -> Vec<u8>;
pub fn stellar_transaction_hash(network: StellarNetwork, tx: &Transaction) -> [u8; 32];
pub fn encode_stellar_envelope(tx: Transaction, signatures: Vec<DecoratedSignature>) -> Result<Vec<u8>, String>;
pub fn decode_stellar_envelope(bytes: &[u8]) -> Result<DecodedStellarEnvelope, String>;
pub fn verify_stellar_envelope(d: &DecodedStellarEnvelope, i: &StellarTransactionIntent) -> Result<(), StellarMismatch>;

// signing/stellar.rs (KD16)
pub enum SignerKey { Ed25519([u8; 32]) }
pub trait StellarSigner {
    fn signer_key(&self) -> SignerKey;
    fn sign_hash(&self, hash: &[u8; 32]) -> Result<DecoratedSignature, String>;
}
pub(crate) struct Ed25519HashSigner { /* Zeroizing seed, owned by the session */ }

// stellar_session.rs  (mirrors bitcoin_session.rs)
impl StellarSigningSession {
    pub fn new() -> Self;
    pub fn lock(&mut self);
    pub fn is_locked(&self) -> bool;
    pub fn account_info(&self, h: &StellarAccountHandle) -> Result<StellarAccountInfo, String>;
    pub fn remove_account(&mut self, h: &StellarAccountHandle) -> Result<(), String>;
    pub fn sign_transaction(&self, h: &StellarAccountHandle, i: &StellarTransactionIntent,
        refreshed_sequence: i64, ledger_close_time: u64) -> Result<SignedStellarTransaction, StellarSigningError>;
}

// stellar_vault.rs  (mirrors bitcoin_vault.rs)
pub fn seal_stellar_seed_account(seed: &[u8], index: u32, wrapping_key: &[u8; 32], nonce: &[u8; 12])
    -> Result<(StellarAccountId, String), VaultError>;
pub fn open_stellar_account_vault(expected: &StellarAccountId, record: &str, wrapping_key: &[u8; 32])
    -> Result<(StellarSigningSession, StellarAccountHandle), VaultError>;
pub fn export_stellar_account_secret(expected: &StellarAccountId, record: &str, wrapping_key: &[u8; 32])
    -> Result<Zeroizing<String>, VaultError>;
```

`StellarSigningError` is `Session(String)` or `Mismatch(StellarMismatch)`. Function names carry the `stellar` prefix because `accounts`, `transactions` and `signing` re-export chain functions at their parent level, as `derive_solana_address_from_seed` and `sign_solana_message` do today.

The signer interface lets a future signer kind (for example a rotated signer or a hardware signer) replace `Ed25519HashSigner` without changing the builder, payload, envelope or verifier modules. No other signer kind is implemented in this phase.

### Signing flow

`sign_transaction` fails closed on the first error:

1. Check the session is unlocked and the handle is live.
2. Check `intent.source` equals the handle's account (R15.4).
3. `validate_stellar_intent`: exactly one operation of an allowed type, `sequence == refreshed_sequence + 1`, `fee_per_operation ≤ confirmed_max_fee`, `max_time` finite and at most 300 seconds after `ledger_close_time`, memo, amounts and ChangeTrust asset valid, muxed destinations only for Payment (R15.2, R15.5, R15.6, R15.9, R15.12, R13.5).
4. `build_stellar_transaction`: source `MuxedAccount::Ed25519`, fee = `fee_per_operation × 1`, `PRECOND_TIME { min_time: 0, max_time }`, memo, one operation with no source, `ext = 0` (R15.2, R15.3, R15.11).
5. `stellar_transaction_hash = SHA-256(stellar_signature_payload)`, where the payload is `network_id ‖ ENVELOPE_TYPE_TX (2) ‖ XDR(Transaction)` (R1.1, R15.17).
6. `signer.sign_hash(hash)`: Ed25519 over the 32-byte hash, hint = last 4 bytes of the public key (R15.18, R15.19).
7. `encode_stellar_envelope` produces `ENVELOPE_TYPE_TX` only (R15.10).
8. `decode_stellar_envelope`, recompute the hash, verify the signature over that hash, and run `verify_stellar_envelope`. Any difference fails (R15.15, R15.20).
9. Return the envelope and hash (R15.16).

`verify_stellar_envelope` returns `StellarMismatch::{Network, Source, Sequence, Fee, Preconditions, OperationCount, OperationSource, OperationType, Destination, MuxedId, Asset, Amount, StartingBalance, TrustLimit, Memo, EnvelopeType}` (R15.7, R15.8, R15.13).

### Multi-signature guard

The app's pure `stellar_send_gate.dart` blocks signing unless the account's only signer is the master key and its weight is at least the medium threshold. CreateAccount, Payment and ChangeTrust are medium-threshold operations (R15.14). This is a policy check over `signers` and `thresholds`, so a later phase can change it without touching the core.

## Flutter and Rust bridge architecture

### Bridge rules

- `stellar_transaction.rs` parses decimal strings with the core parsers, builds a core `StellarTransactionIntent`, calls `sign_transaction`, and returns `SignedStellarDto { envelope_xdr_base64, transaction_hash_hex }`. It contains no builder or policy code.
- `stellar_vault.rs` wraps seal, open and export, generates wrapping keys and nonces with `rand`, and owns `Zeroizing` buffers.
- `stellar_signing_account.rs` holds the opaque session and handle and exposes `account_info`, `sign` and `close`.
- Error mapping follows the existing adapters (`bitcoin_transaction.rs`, `bitcoin_vault.rs`): custody and parsing errors cross as `String`; signing mismatches cross as `{code, field}` from `StellarMismatch`, defined in `stellar_transaction.rs`.
- The four bridge files mirror the existing Bitcoin adapter names (`bitcoin_account.rs`, `bitcoin_signing_account.rs`, `bitcoin_transaction.rs`, `bitcoin_vault.rs`).
- FRB bindings are regenerated mechanically and excluded from the size rule.

```rust
pub struct StellarIntentDto {
    pub network: String, pub source: String, pub refreshed_sequence: String,
    pub ledger_close_time: String, pub fee_per_operation: u32, pub confirmed_max_fee: u32,
    pub max_time: String, pub memo_type: String, pub memo_value: String,
    pub operation: StellarOperationDto,
}
```

### Dart layering

```mermaid
flowchart TB
  Screen["Screen widgets"] --> VM["View model (ChangeNotifier)"]
  VM --> Intent["transfers/stellar_intent_service"]
  Intent --> Pure["Pure policies<br/>selector, memo policy, send gate, fee"]
  Intent --> Sign["transfers/stellar_signing_coordinator"]
  Sign --> Guard["SensitiveAccessGuard.verify"]
  Sign --> Crypto["crypto/stellar_native_crypto (FRB)"]
  Intent --> Lock["submission/source_lock"]
  Intent --> Store["submission/journal_store"]
  Store --> Codec["submission/journal_codec"]
  Recon["submission/reconciliation_service"] --> SM["submission/journal_state_machine (pure)"]
  Recon --> Ev["submission/submission_evidence (pure)"]
  Recon --> Sched["submission/relay_scheduler"]
  Recon --> Endp["network/endpoints/*"]
  Endp --> Trans["network/stellar_http_transport"]
  Endp --> Codecs["network/codecs/*"]
```

View models hold presentation state and call services. They do no ledger math, serialization, network calls or signing decisions. The UI reuses existing navigation (`app_routes.dart`), theme and components.

### Family codec change (R1.6, R1.7, R1.11)

```dart
enum ChainFamily { evm, solana, tron, bitcoin, stellar }

static ChainFamily? tryFromWireValue(String? value) {
  final v = value?.trim().toLowerCase();
  if (v == null || v.isEmpty || RegExp(r'^\d+$').hasMatch(v)) return ChainFamily.evm; // Legacy_EVM_Key
  return switch (v) {
    'evm' => ChainFamily.evm, 'solana' => ChainFamily.solana, 'tron' => ChainFamily.tron,
    'bitcoin' => ChainFamily.bitcoin, 'stellar' => ChainFamily.stellar,
    _ => null,
  };
}
```

`fromWireValue` delegates to it. Callers that parse network entries, tokens and stored family lists drop entries whose family is `null`. Dart's exhaustive switches force each existing switch on `ChainFamily` to handle `stellar`; legacy paths return "unsupported" and dispatch to Stellar views.

## Vault provisioning and migration

### Storage layout

| Key | Store | Contents | Older build |
| --- | --- | --- | --- |
| `stellar_manifest_v1_{identity}` | Secure storage | `{schema:1, removed, accounts:{"{index}":{gAddress}}}` | Ignored |
| `stellar_vault_v1_{identity}_{index}` | Secure storage | `{schema:1, gAddress, encryptedVault, wrappingKey}` | Ignored |
| `stellar_public_v1_{identity}` | SharedPreferences | `{schema:1, gAddress, index, admissions:{...}}` | Ignored |
| `stellar_journal_v1_{identity}_{networkKey}` | Secure storage | Active journal entries | Ignored |
| `stellar_journal_archive_v1_{identity}_{networkKey}` | Secure storage | Compact terminal records | Ignored |
| `stellar_active_network_v1` | SharedPreferences | Stellar view selection | Ignored; legacy `_keyActiveNetworkKey` unchanged (R22.10) |
| `stellar_discovery_v1_{seedGroupId}` | SharedPreferences | `{lastStellarScanAt, recheck, coverageLimited}` | Ignored |
| `discovery_exclusions_{seedGroupId}` | SharedPreferences | `["3","7"]` | Ignored |

`{identity}` follows the Bitcoin store's `_identity` helper (`Uri.encodeComponent` of the lowercase wallet identity). The vault envelope follows `owllet-core/src/vault.rs`: `{version:1, algorithm:"AES-256-GCM", family:"stellar", address, nonce_hex, ciphertext_hex}`, AAD `owllet-wallet:v1:AES-256-GCM:stellar:{G…}`. The plaintext is the 32-byte Ed25519 seed. G-addresses are stored exactly.

### Provisioning sequence

```mermaid
sequenceDiagram
  participant WS as WalletService._initializeDerivedWallet
  participant AD as StellarAdmissionService
  participant PS as StellarProvisioningService
  participant ST as StellarAccountStore
  participant PU as StellarPublicStore
  participant CR as StellarNativeCrypto
  WS->>AD: isAdmitted(wallet) (policy, audience, capabilities)
  AD-->>WS: admitted
  WS->>PS: ensureWallet(identity)
  PS->>PS: generation token; coalesce identity:index:generation
  PS->>ST: read manifest and record
  alt record exists
    PS->>CR: open and verify G (no reseal, R4.12)
  else absent
    PS->>CR: mnemonicToSeed, seedWalletIdentity(index) must equal wallet (R4.2)
    PS->>CR: seal_stellar_seed_account
    PS->>ST: createIfAbsent, read back, reopen and verify (R4.3)
  end
  PS->>PU: write G-address and Policy_Admission_Record (R4.11)
```

The service mirrors `BitcoinProvisioningService`: coalescing (R4.5), generation checks before every write (R4.6), wiped seeds, refusal for imported wallets (R4.7) and per-wallet failure isolation (R4.10).

### Removal and reset

`StorageService.removeWallet` delegates in this order under `withWalletLock`:

1. The UI has already shown the R4.13 warning when the active journal has open entries.
2. `DiscoveryExclusionStore.add(seedGroupId, index)` (R18.24).
3. Existing account-list update.
4. If the group has no accounts left, `DiscoveryExclusionStore.deleteGroup` and the Stellar discovery record (R18.29).
5. `StellarAccountStore.deleteWallet`, `StellarPublicStore.delete`, journal and archive deletion (R4.9).

A crash between steps 2 and 3 leaves an exclusion for an existing account. Discovery treats existing accounts as saved, so this is harmless.

## Account derivation and recovery state machines

### Per-index evidence (R18.6–18.8, R18.33)

```text
IndexEvidence = { saved, excluded, legacy: positive|negative|pending, stellar: StellarEvidence|notAdmitted }
StellarEvidence = { existence: found|not_found|unavailable, history: activity_found|no_activity_proven|
                    no_activity_in_coverage|unavailable }

evaluate(e):
  if e.saved                      -> SAVED (resume provisioning if incomplete, R18.34; resets the run, never restored again)
  if e.excluded                   -> EXCLUDED (resets the run, never restored)
  if e.legacy == positive or stellarPositive(e) -> USED (resets the run)
  pending = {}
  if e.legacy == pending          -> pending += legacy
  if stellarUnavailable(e)        -> pending += stellar
  if pending not empty            -> PENDING(pending)      (resets the run; both kept, R18.8, R18.33)
  if e.stellar.history == no_activity_in_coverage -> UNUSED_COVERAGE_LIMITED (run + 1)
  else                            -> UNUSED (run + 1)

scan stops when run == 5 or i == 20 (R18.12, R18.35)
```

The run counts only consecutive, definitively unused indexes, so the scan never counts across an unknown index (Codex contract acceptance). Because a pending index resets the run, the scan has already checked five unused indexes after it; resolving the re-check later restores the index if it is used and never needs to extend the scan. The Stellar_Catch_Up_Scan applies the same rule with Stellar evidence only. Fixture: `discovery/scenarios.json` cases `pending_breaks_unused_run_*` (saved 0, unused 1–4, pending 5, unused 6, funded 7).

`PENDING({legacy})` keeps the existing `from` checkpoint behavior. `PENDING({stellar})` records the index in `stellar_discovery_v1_{seedGroupId}.recheck`. `PENDING({legacy, stellar})` records both; resolving one leaves the other pending.

### Discovery save guard (R18.31, R18.32)

```text
DiscoverySaveGuard.saveIfStillPermitted(seedGroupId, runId, index, material, save):
  // network I/O for evidence happened before this call, outside the lock
  withWalletLock:
    if vault locked                                -> abort(locked)
    if seed group has no accounts                  -> abort(removed)
    if current run id for the group != runId       -> abort(superseded)   // reset or re-import
    if index in DiscoveryExclusionStore(seedGroupId) -> abort(excluded)
    if wallet list already contains the index      -> resume provisioning; return
    save(material)
```

Seed_Discovery, Stellar re-checks and the Stellar_Catch_Up_Scan all call this guard. A late provider reply after removal, lock, reset or re-import is dropped. The wallet lock is never held during a network request (R18.32).

D17 (decided) applies the exclusion set and the save guard to all chains. Because both live in `lib/services/discovery/`, they change EVM, Solana, TRON and Bitcoin discovery. Regression tests for each family (R26.19) check two things: a removed account is never restored by a later scan, and discovery results for accounts that were never removed match the current behavior.

### Scan state machine

```mermaid
stateDiagram-v2
  [*] --> Scanning
  Scanning --> Scanning: evaluate index, save through guard, i++
  Scanning --> Paused: vault locked (seed wiped, R18.14)
  Paused --> Scanning: unlock, resume from checkpoint
  Scanning --> Stopped: guard reports removed or superseded (R18.15)
  Scanning --> Complete: i == 20 or 5 consecutive unused (R18.12)
  Complete --> Rechecking: pending indexes remain
  Rechecking --> Rechecking: backoff retry (R18.16, R18.22)
  Rechecking --> Complete: all pending resolved
  Complete --> [*]: delete legacy checkpoint; keep exclusions and Stellar record
```

The Stellar_Catch_Up_Scan (R18.11) runs the same machine with Stellar evidence only, when `lastStellarScanAt` is absent or older than the group's first Stellar admission.

### Recovery messaging (R18.19–18.23)

| Evidence at scan end | Message | Action |
| --- | --- | --- |
| Any Stellar index pending | "Stellar check failed temporarily. Owllet will retry." | Automatic and manual retry |
| Any `UNUSED_COVERAGE_LIMITED` | "Older Stellar history could not be checked. If you used an account long ago and closed it, add it manually." | Add account, restore removed account |
| Neither | None | None |

## Offline address availability

| Policy_Admission_Record | Gateway | Cached policy | Behavior |
| --- | --- | --- | --- |
| Present | Unreachable | Any | Show stored G-address and QR. Show last-known balances marked stale with their time, never zero (R19.23). Sends and Trustline changes unavailable |
| Present | Reachable | Fresh, admits | Full functionality |
| Present | Any | Older than 24 h | Show address and stale values; block sends and Trustline changes (R22.4) |
| Present | Reachable | Fresh, disables | Hide actions; read-only reconciliation continues (R22.6) |
| Absent | Any | Never admitted | Stellar not shown (R22.3) |
| Absent | Reachable | Admits, capabilities unavailable | Not provisioned (R4.1) |

Address display reads only `stellar_public_v1_{identity}` and never opens the vault.

## Ledger-aware activation and reserve calculations

`stellar_activation.dart` maps the lookup result kind only: `found` → `active`, `not_found` with a ledger → `unactivated`, `unavailable` → `activation_unknown`, no completed lookup → `address_available` (R5.1–5.6). It never reads balances.

`stellar_reserves.dart`:

```text
minimumBalance  = (2 + numSubentries + numSponsoring - numSponsored) * baseReserve
spendableXlm    = max(0, xlmBalance - minimumBalance - xlmSellingLiabilities)
spendableAsset  = max(0, trustlineBalance - trustlineSellingLiabilities)
receiveCapacity = trustlineLimit - trustlineBalance - trustlineBuyingLiabilities
spendability    = stale(ledger) or stale(account) or completeness != complete -> spendability_unknown
                  spendableXlm == 0 -> reserve_only ; else spendable
```

All values are BigInt stroops (R7.1–7.11). Worked examples at `baseReserve = 5,000,000`:

| Case | Balance | Subentries | Sponsoring/Sponsored | Minimum | Spendable | State |
| --- | --- | --- | --- | --- | --- | --- |
| Activated with 1 XLM | 10,000,000 | 0 | 0/0 | 10,000,000 | 0 | `reserve_only`, receives XLM |
| 2 XLM | 20,000,000 | 0 | 0/0 | 10,000,000 | 10,000,000 | `spendable` |
| 2 XLM + USDC trustline | 20,000,000 | 1 | 0/0 | 15,000,000 | 5,000,000 | `spendable` |
| Externally sponsored, 0 XLM | 0 | 0 | 0/2 | 0 | 0 | `reserve_only`, sponsored note (R7.11) |
| Add USDC at 1.2 XLM | 12,000,000 | 0 | 0/0 | 10,000,000 | 2,000,000 | Blocked, needs 5,000,100 (R8.8) |

Balance display reads `/account` only and never waits for `/history` (R19.23, design review 5).

## Memo and muxed-address validation

Memo parsing, validation and display live only in Stellar_Core (`transactions/stellar_memo.rs`), reached through FRB. Dart keeps the parsed result and its origin.

| Type | Accepted input | Rejected | Canonical display |
| --- | --- | --- | --- |
| `none` | Absent | Any value | "No memo" |
| `text` | UTF-8 encoding of 0–28 bytes, exactly as supplied | More than 28 bytes; nothing trimmed or normalized | Verbatim; edge whitespace marked |
| `id` | `^[0-9]+$`, ≤ 18446744073709551615 | Empty, sign, whitespace, non-digit, overflow | Decimal without leading zeros |
| `hash`, `return` | `^[0-9a-fA-F]{64}$` | Anything else | 64 lowercase hex |

`stellar_memo_policy.dart` merges sources (`qr`, `payment_request`, `provider_instruction`, `manual`): no memo gives `none`, equal memos give that memo, differing memos give `conflict` (R11.15). An M_Address with any memo other than `none` is rejected with the R13.7 explanation (D5).

SEP-29 gate (R12):

| Destination | Flag | Fresh | Memo | Result |
| --- | --- | --- | --- | --- |
| M_Address | not checked | n/a | `none` | allow |
| G | any | no, or `unavailable` | any | block_refresh_required |
| G | `required` | yes | `none` or empty `text` | block_memo_required |
| G | `required` | yes | other | allow |
| G | `not_set` | yes | `none` | allow_after_acknowledgement |
| G | `not_set` | yes | other | allow |

`stellar_operation_selector.dart` (R9, R10, R13):

```text
select(dest, assetIsNative, preflight, ledger, now):
  base == source                         -> reject(self_send)
  preflight stale or existence unavailable -> block(refresh_required)
  !native and base == asset.issuer       -> reject(issuer_destination)
  existence == not_found:
    dest is muxed                        -> reject(muxed_unfunded)
    !native                              -> reject(destination_unactivated)
    ledger stale                         -> block(reserve_unknown)
    -> CreateAccount
  -> Payment
```

The memo is not an input, so it cannot bypass a failed lookup (R9.3).

## Trustline and USDC management

```dart
// assets/stellar_pinned_assets.dart
const pinnedUsdc = {
  'stellar:pubnet':  ('USDC', 'GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN'),
  'stellar:testnet': ('USDC', 'GBBD47IF6LWK7P7MDEVSCWR7DPUWV3NY3DTQEVFL4NAT4AQH3ZLLFLA5'),
};
// Circle issuer table, retrieved 2026-12-26. Independent sign-off pending (B7).
```

`isVerified(asset, network, gatewayList) = pinned[network] == asset && gatewayList.contains(asset)` (R8.4, R8.5). XLM is always verified. Other held assets are read-only and labeled unverified (R8.14). QR, payment-request and deep-link entry use the same rule (R8.15, R10.2).

| Ledger flags | Display | Receive | Send |
| --- | --- | --- | --- |
| No trustline | "Set up USDC" | No | No |
| `AUTHORIZED` | Active | If Receive_Capacity > 0 | Yes |
| `AUTH_REQUIRED`, not authorized | Pending authorization | No | No |
| `AUTHORIZED_TO_MAINTAIN_LIABILITIES` | Restricted | No | No |
| `AUTH_CLAWBACK_ENABLED` | Disclosure | As above | As above |

Add creates `ChangeTrust { asset, limit: i64::MAX }`, shows code, full issuer, limit, reserve and fee, and is blocked when Spendable_XLM < Base_Reserve + max fee (R8.6–8.8). Remove requires zero balance and liabilities and uses `limit: 0` (R8.12). Both take the Source_Lock and the journal.

## Transaction construction, signing and verification

```mermaid
sequenceDiagram
  participant U as User
  participant VM as Send/Review view model
  participant IS as StellarIntentService
  participant EP as network/endpoints
  participant L as SourceLock
  participant SC as StellarSigningCoordinator
  participant J as JournalStore
  U->>VM: destination, asset, amount, memo
  VM->>IS: prepare
  IS->>EP: destination, account, ledger, fees
  IS->>IS: selector, memo policy, send gate (pure)
  IS-->>VM: review model
  U->>VM: confirm
  VM->>IS: confirm (Intent_ID created once, R16.2)
  IS->>L: acquire(network, source)
  IS->>EP: account-sequence, destination, ledger (fresh)
  IS->>IS: re-run pure policies
  alt changed
    IS-->>VM: changed fields, require reconfirmation (R9.7, R12.8)
  else unchanged
    IS->>SC: sign(intent, refreshedSequence, ledgerCloseTime)
    SC->>SC: SensitiveAccessGuard.verify, open vault, sign, close
    SC-->>IS: envelope + hash
    IS->>J: atomic persist + read-back (R16.3); failure discards (R16.4)
  end
```

The Validity_Window defaults to 120 seconds and is capped at 300 seconds after the ledger close time from `/ledger` (R15.9). Fees: `fee_per_operation = max(network_minimum, recommended)`, where `network_minimum` is `baseFeeStroops` from a `/ledger` or `/fees` response whose `observedLedger` is within the 60 s ledger Freshness_Limit (R14.8). There is no fixed floor. Without a fresh minimum, signing is blocked and the ledger parameters are refreshed (R14.9). Stale percentiles can only raise the fee; when fee statistics are unavailable the fresh minimum is used with a notice (R14.6). Explicit confirmation above 10,000 stroops (R14.5).

## Submission journal and reconciliation

### Journal records

Active entry (secure storage):

```json
{
  "schema": 1, "intentId": "6f1c2a8e-3b7d-4c11-9f0a-2d5e8b9c1a47", "networkKey": "stellar:testnet",
  "source": "GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6",
  "sequence": "123456789012345", "maxTime": "1798281720", "transactionHash": "3f6c…",
  "envelopeXdr": "AAAAAgAAAAA…",
  "summary": {"operation": "payment", "destination": "G…", "asset": "native", "amount": "50000000", "memoType": "id", "memoValue": "42"},
  "state": "pending",
  "attempts": [{"n": 1, "startedAt": "2026-12-26T10:00:01Z", "outcome": null}],
  "createdAt": "2026-12-26T10:00:00Z", "updatedAt": "2026-12-26T10:00:01Z", "escalation": null
}
```

Compact terminal record (R16.36): `{schema, intentId, networkKey, source, sequence, transactionHash, summary, outcome, terminalAt, feeChargedStroops?}`.

### Capacity and durability (design review 3)

| Item | Value (proposed for Shared_Contract v1) | Reason |
| --- | --- | --- |
| Active journal bound | 32 entries or 128 KiB per identity and network | The Source_Lock allows one non-inert entry per source; the rest are unresolved or needs-review |
| Active full | Fail closed for new transactions; never evict open entries (R16.20) | Safety |
| Terminal archive bound | 2,000 records or 512 KiB per identity and network | About 250 bytes per record |
| Terminal retention | 90 days, matching the Display_Window; oldest terminal records evicted first when full (R16.19) | 2,000 records cover about 22 sends per day for 90 days |
| Write path | Serialize, write, read back, compare, under a per-journal mutex | Detect partial or failed writes |
| Write failure | No relay; envelope discarded if the entry was never persisted (R16.4) | Never submit without a durable record |

The earlier draft kept 256 full entries for 30 days, which nine finalized sends per day could fill before pruning. Separating active entries from compact terminal records fixes that. Platform durability tests (B12) cover Android Keystore-backed and iOS Keychain-backed storage with process kills during write, value-size limits at the bounds, and restart read-back.

### Attempt records and crash recovery (R16.34)

Before each relay, the store writes a new attempt with `outcome: null`. After the response, it writes the outcome. On restart, any attempt with `outcome: null` is an Uncertain_Relay.

| Crash point | State after restart | Next step |
| --- | --- | --- |
| Before persist | No entry | Nothing submitted; the user may confirm again, which signs a new envelope after a fresh sequence read |
| After persist, before attempt record | `pending`, no attempts | Relay attempt 1 |
| After attempt record, before or after relay | `pending`, attempt with `outcome: null` | Treat as `unknown_outcome`; check status by hash first; relay identical bytes only if not found and before `maxTime` |
| After provider accepted, before outcome write | Same as above | Status by hash finds `pending` or `success` |
| After success, before state update | `unknown_outcome` | Status finds `success`; confirm |

### Evidence classes (KD6)

`submission_evidence.dart` separates two questions.

**Inertness** (releases the lock): an observation proves the envelope can never execute.
- `SequenceObservation.coherent && sequence >= entry.sequence`, or
- `SequenceObservation.coherent && closeTime > entry.maxTime` (the account read and the ledger close time come from the same atomic provider read).

**Finality** (sets a terminal outcome): positive evidence of what happened.

| Evidence | Outcome |
| --- | --- |
| Status by hash `success` | `confirmed` |
| Status by hash `failed` (applied) | `failed`, fee charged |
| Sequence lookup finds this hash, successful | `confirmed` |
| Sequence lookup finds this hash, failed | `failed` |
| Sequence lookup finds another hash at this sequence | `superseded` (with that transaction's success or failure) |
| One coherent observation: `closeTime > maxTime` and `sequence < entry.sequence` | `expired` (R16.12) |
| Definitive_Rejection under the relay-history rule below | `rejected` |
| Sequence consumed, lookup `not_found_in_coverage` or `scanExhausted` | `unresolved`, never terminal |

### Rejection classification with relay history

The gateway reports the raw `resultCode` and a `class`. The app decides finality using its attempt history.

| Result code | Clean first relay (no Uncertain_Relay) | Any earlier Uncertain_Relay |
| --- | --- | --- |
| `txMALFORMED` | Definitive | Definitive |
| `txBAD_AUTH`, `txBAD_AUTH_EXTRA`, `txNOT_SUPPORTED` | Definitive | Non-definitive: reconcile |
| `txTOO_LATE` | Never definitive alone; use the expiry rule | Same |
| `txBAD_SEQ`, `txNO_ACCOUNT`, `txINSUFFICIENT_BALANCE`, `txINSUFFICIENT_FEE`, `txINTERNAL_ERROR` | Non-definitive | Non-definitive |
| `TRY_AGAIN_LATER`, 429, 5xx, timeout | Non-definitive; retry allowed | Same |

A `rejected` entry that is not yet inert keeps being observed. If a later observation shows the hash applied, the entry moves to `confirmed` or `failed`. New matching intents show the Duplicate_Intent_Warning (R16.35).

### State machine

```mermaid
stateDiagram-v2
  [*] --> pending: persisted (R16.3)
  pending --> unknown_outcome: Uncertain_Relay or non-definitive result
  pending --> submitted: accepted or duplicate
  pending --> rejected: definitive (relay-history rule)
  unknown_outcome --> submitted: accepted on retry
  unknown_outcome --> rejected: definitive (relay-history rule)
  submitted --> confirmed: hash success
  submitted --> failed: hash applied, failed
  unknown_outcome --> confirmed: hash success
  unknown_outcome --> failed: hash failed
  submitted --> expired: coherent observation past maxTime, seq below
  unknown_outcome --> expired: same
  submitted --> seq_consumed: coherent seq >= entry seq, hash not found
  unknown_outcome --> seq_consumed: same
  rejected --> confirmed: later hash success while not inert (R16.35)
  rejected --> failed: later hash failure while not inert
  seq_consumed --> confirmed: lookup finds this hash, successful
  seq_consumed --> failed: lookup finds this hash, failed
  seq_consumed --> superseded: lookup finds another hash (success or failure)
  seq_consumed --> unresolved: lookup not_found_in_coverage or scanExhausted
  unresolved --> confirmed: later evidence
  unresolved --> failed: later evidence
  unresolved --> superseded: later evidence
  unresolved --> needs_review: 7 days without resolution (R16.28)
  needs_review --> confirmed: later evidence
  needs_review --> failed: later evidence (late failure)
  needs_review --> superseded: later evidence
  needs_review --> reviewed: user marks reviewed (R16.31)
  confirmed --> [*]: compact (R16.36)
  failed --> [*]: compact
  expired --> [*]: compact
  superseded --> [*]: compact
  reviewed --> [*]: compact
```

`rejected` becomes compact only after it is inert.

### Source_Lock rule (R16.5, R16.32)

`lockHeld(source, network) = ∃ entry with entry.source == source and state ∈ {pending, submitted, unknown_outcome, rejected} and not provenInert(entry)`. States `seq_consumed`, `unresolved`, `needs_review` and every terminal state are inert. While the gateway is unreachable, the lock stays held with a "Waiting for the network" message. Because `maxTime` is at most 300 seconds after the signing-time ledger, the first coherent observation after that releases the lock.

### Retry and reconciliation schedule

| Phase | Action | Limit |
| --- | --- | --- |
| Relay | 1 initial attempt plus up to 3 retries of identical bytes at 2 s, 4 s, 8 s, or the server's `retryAfterSeconds` if larger | 4 attempts total, never after `maxTime` (R16.6) |
| `in_flight` from gateway | Wait `retryAfterSeconds`, then status by hash before any further relay | Counts as no attempt |
| Observation | Status by hash every 5 s for 2 minutes, then every 15 s, plus `/account-sequence` | Until terminal or inert |
| Sequence consumed | `/sequence-lookup`, retried with backoff up to 3 times | Then `unresolved` |
| Unresolved | Re-check at 1 min, 5 min, 15 min, 1 h, then every 6 h | 7 days, then `needs_review` (R16.27, R16.28) |
| Needs review | Daily re-check | Until reviewed (R16.31) |

During a rollout pause or read-only maintenance, observation continues through the allowed routes (R16.18).

### Duplicate_Intent_Warning (R16.30)

`duplicate_intent_policy.dart` returns true when an entry from the same source in `unresolved`, `needs_review` or non-inert `rejected` has the same destination, asset and amount. The app never offers a replacement (R16.33).

## Backend services and provider abstractions

### Route registration

```rust
// networks.rs configure() — the only edit
web::scope("/networks")
    .service(web::scope("/{networkKey}/stellar/v1").configure(super::stellar::configure))
    // existing resources unchanged
```

`stellar::configure` validates the network key (R1.8), sets a scope-level `JsonConfig` limit and an error handler that maps extractor errors to `STELLAR_UNKNOWN_FIELD`, `STELLAR_PAYLOAD_TOO_LARGE` or `STELLAR_INVALID_REQUEST` without echoing request bytes, and registers handlers. `parse_network_key` stays unchanged, so legacy routes keep rejecting Stellar keys (R22.9). `stellar:mainnet` stays in merchant code; `services::stellar::network::from_merchant_key` is the single conversion boundary (R1.12).

### Thin handler shape

```rust
// handlers_account.rs (illustrative)
async fn account(path: NetworkPath, req: HttpRequest, body: web::Json<AccountRequest>,
                 deps: web::Data<StellarDeps>) -> HttpResponse {
    let network = path.network()?;                                     // network.rs
    let identity = auth::authorize(&req, &deps.pool, &body.wallet_address).await?;   // auth.rs
    deps.rate_limit.check(&identity, Bucket::General).await?;          // rate_limit.rs
    let result = deps.account_service.account(network, &body.account_id).await;     // account_service.rs
    errors::respond(result)                                            // errors.rs
}
```

### Authentication (R19.17)

`auth.rs` calls `settings::normalize_wallet_address(&body.wallet_address)`. An invalid identity returns `400 STELLAR_INVALID_REQUEST`. The normalized lowercase identity is passed to `authorize_wallet_request`, which compares it with the lowercased session wallet (`settings.rs` 621). Its 401 and 403 responses are mapped to `STELLAR_UNAUTHORIZED` and `STELLAR_FORBIDDEN`. No other field is normalized: G-addresses, M-addresses, envelope bytes and memo values pass through byte-identical.

### Provider trait

```rust
#[async_trait]
pub trait StellarDataProvider: Send + Sync {
    fn id(&self) -> &'static str;
    fn capabilities(&self) -> ProviderCapabilities;
    async fn latest_ledger(&self) -> Result<LedgerHeader, DataError>;
    async fn account(&self, id: &AccountId) -> Result<AccountLookup, DataError>;          // complete or error
    async fn account_sequence(&self, id: &AccountId) -> Result<SequenceObservation, DataError>; // atomic
    async fn data_entry(&self, id: &AccountId, name: &str) -> Result<DataEntryLookup, DataError>;
    async fn trustline(&self, id: &AccountId, asset: &Asset) -> Result<TrustlineLookup, DataError>;
    async fn fee_stats(&self) -> Result<FeeStats, DataError>;
    async fn submit(&self, envelope: &[u8]) -> Result<RelayResult, DataError>;
    async fn transaction(&self, hash: &[u8; 32]) -> Result<TxLookup, DataError>;
    async fn transaction_page(&self, id: &AccountId, cursor: Option<&str>, limit: u16) -> Result<TxPage, DataError>;
    async fn history_page(&self, id: &AccountId, q: &HistoryQuery) -> Result<HistoryPage, DataError>;
    async fn activity(&self, id: &AccountId) -> Result<ActivityEvidence, DataError>;
}
```

### Public provider routing (D8)

Initial production uses Public_Providers only (R20.10). These findings shape the routing:
- Antigravity verified that Stellar RPC `getLedgerEntries` reads exact keys only (up to 200 per request) and cannot enumerate trustlines, so held unverified assets (R8.14) need Horizon.
- Antigravity verified that SDF runs no public mainnet RPC.
- The backend already holds `ALCHEMY_API_KEY` and `ANKR_API_KEY` (`config.rs`), which `routes/blockchain/helpers.rs` turns into EVM endpoints (`https://{network}.g.alchemy.com/v2/{key}`, `https://rpc.ankr.com/{slug}/{key}`).
- Alchemy documents Stellar RPC at `https://stellar-mainnet.g.alchemy.com/v2/{apiKey}` with `getLedgerEntries`, `sendTransaction`, `getTransaction` and `getTransactions`.
- Ankr documents a Stellar Horizon API at `https://rpc.ankr.com/http/stellar_horizon/...` (accounts, transactions, operations, ledgers, submission).
- SDF's public mainnet Horizon serves every MVP capability, is rate-limited per IP, has no service-level agreement, is in maintenance mode and keeps one year of history (B20, B23).

The existing keys therefore give a Stellar RPC and a keyed Horizon without new accounts. Whether Owllet's current plans include Stellar, and exactly how Ankr attaches the key to the Horizon path, is verified in B24. Routing is fixed in code, and each capability uses the first available entry in its candidate list:

| Role | Pubnet candidates, in order | Testnet candidates |
| --- | --- | --- |
| Horizon | Ankr Horizon from `ANKR_API_KEY` → SDF public `https://horizon.stellar.org` | SDF `https://horizon-testnet.stellar.org` |
| Stellar RPC | Alchemy Stellar from `ALCHEMY_API_KEY` → optional Ankr Stellar RPC `https://rpc.ankr.com/stellar_soroban/{ANKR_API_KEY}` → none | SDF `https://soroban-testnet.stellar.org` |

The Ankr Stellar RPC candidate (design revision 7, R20.17) is used only when the existing `ANKR_API_KEY` passes the startup probe on its keyed path and Owllet's current plan, including the free tier, serves Stellar RPC; otherwise it is skipped without configuration. The keyless public Ankr endpoint is never a candidate. Its retention is about 7 days, so like Alchemy it serves only RPC capabilities; history, activity, complete accounts and sequence lookup stay on Horizon. Selection fixtures: `backend/tests/fixtures/stellar/acceptance/providers/candidates.json`.

A candidate is skipped when its key is absent or when the startup capability probe (one `getNetwork` or Horizon root call, checking the network passphrase) fails. The probe result is cached and re-checked on the existing runtime refresh cycle, like Bitcoin's capability checks.

| Capability | Horizon-only | When a Stellar RPC is available |
| --- | --- | --- |
| Ledger header, Base_Reserve, base fee | `GET /ledgers?order=desc&limit=1` | RPC `getLatestLedger` with Horizon fallback |
| Fees | `GET /fee_stats` | RPC `getFeeStats` with Horizon fallback |
| Account (complete) | `GET /accounts/{id}` (balances, flags, liabilities, signers, thresholds, data, sponsor counts) plus issuer flags; never a history query, so balances do not depend on history coverage or outages (R17.12, R19.26) | Horizon only |
| Account sequence (coherent) | `GET /accounts/{id}` with its `Latest-Ledger: L` header, `last_modified_ledger <= L`, and the close time from the exact `GET /ledgers/{L}` (cached by `L`, sequence must equal `L`); never `GET /ledgers?order=desc` (B22) | RPC `getLedgerEntries` (atomic `latestLedger: L`) plus `getLedgers(startLedger: L, limit: 1)`, with Horizon fallback |
| Destination existence, SEP-29 data, trustline | `GET /accounts/{id}` | RPC exact keys with Horizon fallback |
| Submit | `POST /transactions_async` | RPC `sendTransaction`; no failover between them for one attempt (R20.6) |
| Status by hash | `GET /transactions/{hash}` | RPC `getTransaction`, then Horizon for older hashes |
| Sequence lookup | `GET /accounts/{id}/transactions` bounded scan (B14) | Horizon only |
| History, activity | `GET /accounts/{id}/operations` and `/payments` | Horizon only |
| Coverage | Root `history_elder_ledger` and latest ledger of the Horizon that served the read (measured: Ankr about 90 days, SDF about 365 days) | RPC `oldestLedger` for status coverage |

`no_activity_proven` requires the Horizon root to report history back to the first ledger. SDF's public Horizon keeps one year, so pubnet reports `no_activity_in_coverage` (D16) without an operator assertion. The earlier `COVERAGE_FULL_HISTORY` setting is removed.

### Configuration

A working production configuration needs no Stellar environment variable (R20.16). The gateway reads existing settings only:

| Existing setting | Used by EVM today | Stellar use |
| --- | --- | --- |
| `ALCHEMY_API_KEY` | EVM RPC candidates in `helpers.rs` | Pubnet Stellar RPC endpoint |
| `ANKR_API_KEY` | EVM RPC candidates in `helpers.rs` | Pubnet Horizon endpoint; optional secondary pubnet Stellar RPC endpoint |
| `REDIS_URL` | Token prices, portfolio snapshots, referral rate limiting | Submission_Lease (after the startup check), shared Stellar caches, per-wallet limits |
| Runtime config (`FeaturePolicy`, maintenance) | All families | `stellarEnabled`, `stellarTestnetEnabled`, `stellarEmergencyShutdown`, maintenance matrix |

Two optional overrides exist only for operators who need them, following `SOLANA_RPC_URL` and `TRON_API_URL`: `STELLAR_HORIZON_URL` and `STELLAR_RPC_URL`. When set, an override is placed first in its pubnet candidate list. Testnet uses SDF's public endpoints and has no settings.

`config.rs` builds candidate URLs in a Stellar-specific helper next to the existing EVM helpers. It validates every URL as HTTPS without user information, query or fragment (R20.2), following `bitcoin_adapter::provider_urls`. An invalid override makes that network unavailable and never silently falls back (R20.3). Keys embedded in URL paths are credentials: they are never logged, returned, labeled in metrics or sent to Sentry (R20.5).

There are no Stellar API keys, provider accounts, `ROUTE_*` variables, coordination-mode, single-replica or cutoff variables, and no budget variable. The hard stop is the runtime field `stellarEmergencyShutdown` (R19.25).

### Shared backend infrastructure (R20.15)

| Need | Reused component |
| --- | --- |
| HTTP | The shared `reqwest::Client` registered in `routes::blockchain::configure` (5 s connect, 20 s request), with Stellar's tighter per-request timeouts applied per call |
| Redis | The `ConnectionManager` from `server_support::build_redis_connection_manager`, already in `web::Data` |
| Runtime policy and maintenance | `RuntimeConfigService` and `runtime_maintenance_guard` (Stellar only adds a delegated policy function) |
| Authentication | `settings::authorize_wallet_request` through `auth.rs` |
| Global rate limiting | Existing `actix-governor`; Stellar adds per-wallet buckets on the shared Redis or in process |
| Metrics, logs, errors | Existing Prometheus registry (`metrics.rs` registers counters like `bitcoin_metrics.rs`), JSON logging, Sentry with existing scrubbers |

### Outbound budget and shared caches (R20.13, R20.14)

All users share the backend's egress address, so the gateway, not the client, protects the public quota:
- `services/stellar/provider_budget.rs` holds a token bucket per provider. Each bucket rate is a constant in code, set below that provider's published or plan limit (proposed: 3 requests per second for SDF public Horizon; Ankr and Alchemy rates set after B24 confirms Owllet's plan limits). When a bucket is empty, the request returns `unavailable` with `retryAfterSeconds` and makes no provider call. Read failover to another configured provider is allowed.
- `cache.rs` shares ledger (5 s), fees (30 s), assets (1 h) and capabilities (30 s) across all users, in Redis when available and in process otherwise. Identical in-flight reads are coalesced.
- `/account` may be served from a coalesced read up to 5 s old, labeled with its `observedLedger`. `/account-sequence` and `/destination` are never cached, because signing and reconciliation depend on them.
- `metrics.rs` adds fixed-label counters for budget exhaustion and provider 429s, so capacity limits are visible before users report them.

### Envelope verification (`envelope_verify.rs`)

Pure function, no I/O:

1. Size: base64 ≤ 8 KiB, decoded ≤ 6 KiB.
2. Decode with `stellar-xdr` limits; reject trailing bytes; type must be `ENVELOPE_TYPE_TX`.
3. Shape: exactly one operation, no operation source, type in {CreateAccount, Payment, ChangeTrust}, preconditions `NONE` or `TIME` with finite `max_time`, source `KEY_TYPE_ED25519` (R19.13).
4. Hash: `SHA-256(network_id(route) ‖ ENVELOPE_TYPE_TX ‖ XDR(tx))`; must equal `expectedTransactionHash` (R16.22).
5. Signature: for each `DecoratedSignature` whose hint matches an `authorized_signers` key, `VerifyingKey::verify_strict(hash, sig)`. MVP passes `[source master key]` (KD16). None verifying gives `STELLAR_WRONG_NETWORK_SIGNATURE` (R1.9, R1.10).

### Submission coordination (`submit_coordinator.rs`, `submit_lease.rs`)

Adopted from Antigravity's Addendum 1 §2 with two clarifications.

Key: `owllet:stellar:submit:v1:{networkKey}:{transactionHashHex}`, written only after verification succeeds. Owner: random UUID per acquisition.

```mermaid
stateDiagram-v2
  [*] --> absent
  absent --> in_flight: acquire (Lua SET if absent, PX 20000, owner)
  in_flight --> accepted: owner-checked complete (PENDING or DUPLICATE with matching hash)
  in_flight --> stable_rejected: owner-checked complete (txMALFORMED only)
  in_flight --> absent: owner-checked release (transient, ambiguous, auth-class, hash mismatch)
  in_flight --> absent: lease expiry after 20 s (crashed replica)
  accepted --> absent: TTL min(600 s, max(60 s, maxTime - now + 60 s))
  stable_rejected --> absent: same TTL
```

| Request arrives while key is | Response | Provider call |
| --- | --- | --- |
| absent | Acquire, relay once, complete or release | One |
| `in_flight` | HTTP 202, `status: "in_flight"`, `retryAfterSeconds: 2` | None |
| `accepted` | `status: "duplicate"`, same hash | None |
| `stable_rejected` | `status: "rejected"`, `resultCode`, `class: "malformed"` | None |

Clarifications:
- Auth-class codes (`txBAD_AUTH`, `txBAD_AUTH_EXTRA`, `txNOT_SUPPORTED`) are not cached. The gateway cannot know the client's relay history, so it reports `resultCode` and `class` and the app applies the relay-history rule.
- The completion script compares the owner token before writing or deleting. A stale owner is a no-op and increments `lease_lost` (R16.25).

#### Coordination scope and Redis (D20)

`submit_lease.rs` has two stores behind one trait, `LeaseStore`: `RedisLeaseStore` (Lua scripts, following `routes/referrals.rs`'s `redis::Script` precedent) and `ProcessLeaseStore` (an in-process map with the same state machine). Selection needs no new configuration (design revision 5, contract review finding 6):

1. At startup, if `REDIS_URL` yields a connection through the existing `server_support::build_redis_connection_manager`, `submit_lease.rs` runs a compatibility check on a throwaway key: run the acquire script with `PX` expiry, run the owner-checked completion and release scripts, and confirm the key expires. If every step passes, the gateway uses `RedisLeaseStore` (R16.38).
2. `ProcessLeaseStore` is used only when the deployment is recorded as verified single-process: one replica, shared worker state, no overlapping deploys (R16.39). That fact comes from task 2.4's findings, compiled as a code constant; it is not an environment variable. Until it is recorded, the topology counts as unknown.
3. In a replicated or unknown topology, if Redis is not configured, fails the check or errors at runtime, `/submit` returns `503 STELLAR_COORDINATION_UNAVAILABLE` with `retryAfterSeconds: 5` before contacting any provider (R16.37). `/ledger`, `/account-sequence`, `/transaction` and `/sequence-lookup` keep working, and `GET /capabilities` reports `operations.submit: "unavailable"`.
4. The gateway never switches from `RedisLeaseStore` to `ProcessLeaseStore` while running (R16.40).
5. Every relay increments `owllet_stellar_submit_total{scope="shared"|"process", result}` (R16.39).

The device's journal, Intent_ID and Source_Lock are what prevent double payment, and the ledger executes a given envelope at most once. The lease still matters for ambiguous responses: without it, two replicas could relay the same bytes and one would see `txBAD_SEQ` for a transaction the other relayed, which costs an extra reconciliation round on the device. Refusing relays when coordination is missing avoids that silently degraded mode. The app counts `STELLAR_COORDINATION_UNAVAILABLE` as a confirmed non-relay, so it uses no relay attempt.

Before the shared mode is relied on in production, Antigravity confirms the production Redis service (the `.env.example` comment points to Upstash TLS), Lua `EVAL` support, keyed expiry, latency from the backend region, the number of backend replicas and whether deploys overlap (B19).

### Sequence lookup (`sequence_lookup.rs`)

Scans Horizon `GET /accounts/{id}/transactions?order=desc&limit=200&include_failed=true` for up to 5 pages, building each next-page URL from the validated base and the last record's paging token. Failed transactions consume sequence numbers, so they must be included (R16.41). Only records whose `source_account` equals the requested account are compared; incoming payments, fee-bump wrappers paid by the account (`fee_account`) and other sources are skipped.

| Scan event | Response (R16.42) |
| --- | --- |
| Requested-source record at the target sequence | `found`, with `successful` true or false and `feeChargedStroops` |
| Requested-source record below the target | `not_found_in_coverage`, `scanStop: "passed_target"`, `scannedMinSequence` = that sequence |
| Page shorter than 200 records, target not passed | `not_found_in_coverage`, `scanStop: "oldest_record_reached"` (coverage incomplete) |
| Five full pages, target not passed | `not_found_in_coverage`, `scanStop: "page_limit"`, `scanExhausted: true` |

`scannedMinSequence` is the lowest requested-source sequence observed, or `null` when none was observed, including at the page limit. No `not_found_in_coverage` outcome becomes `expired`, `failed` or `rejected` (B14); the app keeps the entry `unresolved`. Reference model and fixtures: `tools/stellar_fixtures/lib/sequence-scan.mjs`, `horizon-only/exchanges.json`, `contract/submission.json`.

### Maintenance and feature policy (`maintenance_policy.rs`, R19.18–19.20)

`middleware.rs` calls `stellar::maintenance_policy::decide(mode, stellar_enabled, transfers_enabled, emergency_shutdown, method, path)` for paths under `/stellar/v1/` before its existing rules. D19 approved authenticated read-only reconciliation during maintenance with an emergency override:

| Operation | Normal | `stellarEnabled=false` | `read_only` | `full` | `transfersEnabled=false` | Emergency_Shutdown |
| --- | --- | --- | --- | --- | --- | --- |
| GET `/capabilities` | Allow | Allow | Allow | Allow | Allow | Allow (reports shutdown, no provider call) |
| GET `/ledger` | Allow | Allow | Allow | Allow | Allow | Block |
| GET `/fees`, `/assets` | Allow | Allow | Allow | Block | Allow | Block |
| POST `/account` | Allow | Allow | Allow | Block | Allow | Block |
| POST `/account-sequence` | Allow | Allow | Allow | Allow | Allow | Block |
| POST `/transaction` | Allow | Allow | Allow | Allow | Allow | Block |
| POST `/sequence-lookup` | Allow | Allow | Allow | Allow | Allow | Block |
| POST `/history` | Allow | Allow | Allow | Block | Allow | Block |
| POST `/destination`, `/activity` | Allow | Block | Allow | Block | Allow | Block |
| POST `/submit` | Allow | Block | Block | Block | Block | Block |

The `full` column allows only the read-only reconciliation set: capabilities, ledger (expiry proof), account sequence (inertness proof), transaction status and sequence lookup. Every allowed POST still requires a wallet session. Emergency_Shutdown (`stellarEmergencyShutdown=true` in runtime policy) overrides every column and blocks all provider traffic; `/capabilities` answers from configuration so the app learns of the shutdown (R19.25). Because the runtime config reloader already falls back to `full` maintenance when configuration is degraded (`RuntimeConfigSnapshot::degraded()`), a degraded backend keeps reconciliation available, and only an explicit emergency shutdown stops it.

Middleware rejections (governor 429, maintenance 503, feature 503) keep their existing bodies. `stellar_error_mapper.dart` accepts both the `stellar.wallet.v1` envelope and these legacy bodies by HTTP status and `Retry-After`. This avoids changing global middleware response shapes (Addendum 1 §10 item 8).

### Redaction (R19.21)

- `middleware::log_api_response` omits response bodies for `/stellar/v1/` paths and logs method, route template, status, elapsed time and error code only, like `/api/provider-lab/`.
- `sensitive_response_key` gains `envelopexdr`, `signedenvelope`, `memovalue`, `memovaluebase64`, `secretkey`, `skey`, `stellarsecret`.
- `sensitive_response_string` and `observability::scrub_sensitive_text` gain patterns for `S[A-Z2-7]{55}` and base64 envelopes beginning `AAAAAg`.
- The scope `JsonConfig` error handler never echoes request bytes.
- Sentry keeps `send_default_pii = false`. Spans and metric labels never carry addresses, memos, hashes or XDR.

### Rate limiting (R19.24, B10)

`rate_limit.rs` adds per-wallet buckets behind the global per-IP governor: 60 requests per minute general, 10 per minute `/activity`, 20 per minute `/submit` (Antigravity proposal). Rejections return 429 with `Retry-After ≥ 1`. Client budgets stay inside these limits:

| Client activity | Budget | Within gateway limit |
| --- | --- | --- |
| Visible Stellar screen sync | `/account` every 30 s, `/account-sequence` on demand | 2–4 per minute |
| Typing a destination | `/destination` debounced to 1 per 3 s | ≤ 20 per minute |
| Background | `/account` every 5 minutes, none while locked | ≤ 1 per minute |
| Reconciliation | Schedule above | ≤ 12 per minute per open entry |
| Discovery | One `/activity` batch in flight per seed group | ≤ 10 per minute |
| Submit | 4 attempts per intent | ≤ 20 per minute |

The transport coalesces identical in-flight requests and always honors `Retry-After`.

## Versioned API contracts

Base path `/api/blockchain/networks/{networkKey}/stellar/v1`; `networkKey` is `stellar:pubnet` or `stellar:testnet`. Every gateway-generated response carries `"schemaVersion": "stellar.wallet.v1"`; ledger-dependent responses carry `observedLedger`. Amounts and u64 values are decimal strings. Request DTOs use `deny_unknown_fields` and pass through `secret_guard.rs`. `walletAddress` is the EVM wallet identity.

| Method | Path | Auth | Purpose |
| --- | --- | --- | --- |
| GET | `/capabilities` | No | Availability, health, limits, coverage |
| GET | `/ledger` | No | Ledger, Base_Reserve, base fee |
| GET | `/fees` | No | Fee statistics |
| GET | `/assets` | No | Approved assets |
| POST | `/account` | Yes | Complete account state or `unavailable` |
| POST | `/account-sequence` | Yes | Atomic sequence observation (new) |
| POST | `/destination` | Yes | Destination preflight |
| POST | `/activity` | Yes | Discovery evidence, up to 20 addresses |
| POST | `/history` | Yes | History page |
| POST | `/submit` | Yes | Verify and relay |
| POST | `/transaction` | Yes | Status by hash |
| POST | `/sequence-lookup` | Yes | Bounded lookup by account and sequence |

Reconciled with Antigravity's proposal: `/health` is folded into `/capabilities` as `status: healthy|degraded|unavailable` per capability, to avoid a second availability surface. `/account-sequence` is new. All example values are illustrative.

`GET /capabilities`

```json
{
  "schemaVersion": "stellar.wallet.v1", "networkKey": "stellar:pubnet", "available": true,
  "status": "healthy",
  "operations": {"account": "healthy", "accountSequence": "healthy", "destination": "healthy",
                 "activity": "degraded", "history": "healthy", "submit": "healthy",
                 "transaction": "healthy", "sequenceLookup": "healthy"},
  "coverage": {"fullHistory": false, "historyOldestLedger": 51200000, "statusOldestLedger": 61113600},
  "limits": {"maxActivityAddresses": 20, "maxRequestBodyBytes": 16384, "maxEnvelopeBase64Bytes": 8192,
             "maxValiditySeconds": 300, "historyPageMax": 100}
}
```

`GET /ledger`

```json
{"schemaVersion": "stellar.wallet.v1", "networkKey": "stellar:pubnet",
 "observedLedger": {"sequence": 61234567, "closeTime": "2026-12-26T10:00:05Z"},
 "baseReserveStroops": "5000000", "baseFeeStroops": "100", "protocolVersion": 30}
```

`POST /account` (complete)

```json
{"walletAddress": "0x9858EfFD232B4033E47d90003D41EC34EcaEda94", "accountId": "GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6"}
```

```json
{
  "schemaVersion": "stellar.wallet.v1", "result": "found", "completeness": "complete",
  "observedLedger": {"sequence": 61234567, "closeTime": "2026-12-26T10:00:05Z"},
  "account": {
    "accountId": "GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6",
    "sequence": "263000830033920001", "numSubentries": 1, "numSponsoring": 0, "numSponsored": 0,
    "balances": [
      {"asset": "native", "balanceStroops": "20000000", "buyingLiabilitiesStroops": "0", "sellingLiabilitiesStroops": "0"},
      {"asset": {"code": "USDC", "issuer": "GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN"},
       "balanceStroops": "125000000", "limitStroops": "9223372036854775807",
       "buyingLiabilitiesStroops": "0", "sellingLiabilitiesStroops": "0", "authorization": "authorized",
       "issuerFlags": {"authRequired": false, "authRevocable": true, "clawbackEnabled": false}}
    ],
    "signers": [{"key": "GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6", "weight": 1}],
    "thresholds": {"masterWeight": 1, "low": 0, "medium": 0, "high": 0}
  }
}
```

`not_found`: `{"schemaVersion": "stellar.wallet.v1", "result": "not_found", "observedLedger": {...}}`. Incomplete or failed reads: HTTP 503 `{"schemaVersion": "stellar.wallet.v1", "error": {"code": "STELLAR_PROVIDER_UNAVAILABLE", "message": "…", "retryAfterSeconds": 5}}`. A partial response with null sections (Antigravity's Option B) is not part of v1 (KD14). It is listed as a v2 extension.

`POST /account-sequence`

```json
{"schemaVersion": "stellar.wallet.v1", "result": "found",
 "observation": {"sequence": "263000830033920002", "ledger": 61234601, "closeTime": "2026-12-26T10:03:00Z", "coherent": true}}
```

`closeTime` is the close time of exactly `ledger`. When the provider cannot prove that the account read belongs to that ledger, the gateway returns `503 STELLAR_OBSERVATION_INCOHERENT` instead of an observation; `not_found` carries `ledger`, `closeTime` and `coherent: true` but no `sequence`.

`POST /destination`, `/activity`, `/history` and `/transaction` keep the shapes from the earlier draft. `/destination` reports `existence`, `memoRequired` (`required`, `not_set`, `unavailable` or `not_checked_muxed`), `trustline` and `observedLedger`. `/activity` reports `existence`, `history` and `coverage`. `/history` reports `items`, `nextCursor`, `coverage` and `truncated`, with `memoValueBase64` for non-UTF-8 text. `/transaction` reports `pending|success|failed|rejected|not_found` with `coverage`.

`POST /submit`

```json
{"walletAddress": "0x9858…", "intentId": "6f1c2a8e-…", "expectedTransactionHash": "3f6c…", "envelopeXdr": "AAAAAgAAAAA…"}
```

| `status` | HTTP | Extra fields | App action |
| --- | --- | --- | --- |
| `accepted` | 200 | `transactionHash`, `observedLedger` | `submitted` |
| `duplicate` | 200 | Same | `submitted` |
| `in_flight` | 202 | `transactionHash`, `retryAfterSeconds` | Wait, then status by hash |
| `rejected` | 200 | `transactionHash`, `resultCode`, `class` (`malformed`, `auth`, `sequence`, `balance`, `fee`, `too_late`, `internal`) | Relay-history rule |
| `unknown` | 200 | `transactionHash`, `relayAttempted`, `retryAfterSeconds?` | `unknown_outcome` |

Verification failures return 400 with `STELLAR_WRONG_NETWORK_SIGNATURE`, `STELLAR_HASH_MISMATCH` or `STELLAR_UNSUPPORTED_ENVELOPE`, without a provider call. If the provider accepts the bytes but no ledger header can be observed, the gateway returns `unknown` with `relayAttempted: true`; it never invents an `observedLedger` and never reports a rejection because metadata is missing.

The authoritative schemas are Shared_Contract v1 (`backend/docs/contracts/stellar/v1/`, revision 1.0.0-draft.2). Its response schemas are discriminated by `result` or `status` and require each variant's evidence fields; examples on this page are illustrative.

`POST /sequence-lookup` (exhausted)

```json
{"schemaVersion": "stellar.wallet.v1", "result": "not_found_in_coverage", "scanStop": "page_limit", "scanExhausted": true,
 "scannedMinSequence": "263000830033919500",
 "coverage": {"fromLedger": 51200000, "toLedger": 61234620, "coverageLimited": true}}
```

### Error codes

| Code | HTTP | Meaning |
| --- | --- | --- |
| `STELLAR_INVALID_REQUEST` | 400 | Schema violation or invalid EVM identity |
| `STELLAR_UNKNOWN_FIELD` | 400 | Extra field |
| `STELLAR_INVALID_ADDRESS` | 400 | StrKey checksum, version or length |
| `STELLAR_SECRET_MATERIAL_REJECTED` | 400 | Secret-like field or value |
| `STELLAR_WRONG_NETWORK_SIGNATURE` | 400 | No signature verifies on this network |
| `STELLAR_HASH_MISMATCH` | 400 | Expected hash differs |
| `STELLAR_UNSUPPORTED_ENVELOPE` | 400 | Type, operations or preconditions |
| `STELLAR_UNAUTHORIZED` | 401 | Session missing or expired |
| `STELLAR_FORBIDDEN` | 403 | Session does not match identity |
| `STELLAR_NETWORK_UNSUPPORTED` | 404 | Unknown Stellar network key |
| `STELLAR_PAYLOAD_TOO_LARGE` | 413 | Bounds exceeded |
| `STELLAR_RATE_LIMITED` | 429 | Per-wallet bucket exceeded |
| `STELLAR_PROVIDER_HASH_MISMATCH` | 502 | Provider returned another hash |
| `STELLAR_NETWORK_UNAVAILABLE` | 503 | Invalid provider override for this network |
| `STELLAR_DISABLED` | 503 | `stellarEnabled=false` for `/destination`, `/activity` or `/submit` (R19.18) |
| `STELLAR_EMERGENCY_SHUTDOWN` | 503 | Emergency_Shutdown active (R19.25) |
| `STELLAR_PROVIDER_UNAVAILABLE` | 503 | Provider error, incomplete answer or outbound budget exhausted (with `retryAfterSeconds`) |
| `STELLAR_OBSERVATION_INCOHERENT` | 503 | Account read and ledger close time cannot be bound to one ledger (B22) |
| `STELLAR_COORDINATION_UNAVAILABLE` | 503 | Required lease store unavailable; nothing relayed (R16.37), with `retryAfterSeconds` |
| `STELLAR_PROVIDER_TIMEOUT` | 504 | Provider deadline exceeded |

### Freshness and bounds

| Item | Value (proposed for v1) |
| --- | --- |
| Ledger parameters | 60 s client freshness; 5 s shared server cache |
| Account state for review | 30 s; `/account-sequence` and destination always re-read before signing |
| Fees | 30 s fresh, 300 s stale with `stale: true` |
| Assets | 24 h client, 1 h server; Pinned_Issuer always applies |
| Rollout policy | 24 h |
| Validity_Window | 120 s default, 300 s maximum after ledger close |
| Provider timeout | 10 s per request; 15 s submit; 30 s overall for `/activity` |
| Request body | 16 KiB; envelope base64 8 KiB |
| Provider response | 4 MiB |
| Concurrency | 8 per provider class, 4 per activity batch |
| Outbound budget | Code constant per provider; 3 requests per second for SDF public Horizon; Ankr and Alchemy set after B24 |
| Endpoint candidates | Pubnet Horizon: Ankr (existing key) → `https://horizon.stellar.org`. Pubnet RPC: Alchemy (existing key) → none. Testnet: `https://horizon-testnet.stellar.org`, `https://soroban-testnet.stellar.org` |

## Transaction history and indexing strategy

The app requests `since = now − 90 days` and pages older results with `nextCursor` until coverage ends (R17.9, D8). Truncated or partial coverage shows "Older history may be missing" (R17.10). Rows are keyed by `(transactionHash, operationIndex)` and merged with journal entries and compact terminal records idempotently by `stellar_history_merge.dart` (R17.5). History never feeds discovery (R17.11).

Under D8, initial production history comes from SDF's public Horizon, which keeps one year: the 90-day Display_Window fits, and older pages stop at the coverage boundary. Antigravity's options remain the path for later growth, behind the same provider trait:

| Option | Summary | Fit |
| --- | --- | --- |
| 0. Existing Alchemy and Ankr keys, SDF public fallback | No new accounts or keys; plan limits and Stellar coverage to verify (B24); SDF fallback has a shared per-IP limit and one-year history | Initial production (corrected D8) |
| 1. Managed RPC + managed Horizon | Fastest paid upgrade; full trustline parity; Horizon is nearing end of life; merges beyond the provider window are missed | First paid step if capacity requires it |
| 2. Managed RPC + indexed data API | Avoids Horizon; trustline-flag parity unverified | Alternative after verification |
| 3. Managed RPC + self-hosted `stellar/wallet-backend` | Full history and exact sequence lookup; operations burden | Later scale target |
| 4. Fully self-hosted | Maximum control, highest cost | Only at very large scale |

The provider trait keeps the choice configurable. A later move to option 3 adds an adapter without changing routes or the contract.

## Rollout, downgrade and rollback behaviour

Rollout follows Solana and TRON's simplicity (KD17). `FeaturePolicy` in `backend/src/services/runtime_config.rs` gains three fields next to the Bitcoin ones (R22.1):

| Field | Default | Effect |
| --- | --- | --- |
| `stellarEnabled` | false | Admits provisioning, receive, send and discovery when capabilities report the network available |
| `stellarTestnetEnabled` | false | Shows testnet only in Non_Production_Builds |
| `stellarEmergencyShutdown` | false | Hard stop: blocks every Stellar route on the gateway and every automatic Stellar request in the app, including reconciliation (R19.25, R22.11) |

`stellar_rollout_policy.dart` is a pure function: `admitted = stellarEnabled && !stellarEmergencyShutdown && capabilities.available` (R22.2). There are no stages, percentages or wallet buckets, and no `STELLAR_BUILD_AUDIENCE` define. The testnet check reads the app's existing build audience (the `BITCOIN_BUILD_AUDIENCE` define today) to decide whether the build is a Non_Production_Build (R1.5). If that define is later renamed to a chain-neutral name, only the one accessor changes.

The release sequence is:
1. Internal testing on Non_Production_Builds with `stellarTestnetEnabled=true`.
2. Signing review and the testnet evidence gates (R26.15, R26.16).
3. A production build with all eight languages (R21.2).
4. Written mainnet approval (R26.18).
5. Set `stellarEnabled=true`.

The runtime config's existing 3-second reloader makes the switch and the emergency shutdown take effect without a deploy.

| Action | Older build | Re-upgrade |
| --- | --- | --- |
| Stellar provisioned, then downgrade | All Stellar keys ignored; legacy active network unchanged | Records reused and verified; reconciliation resumes |
| Pending transaction, then downgrade | Not visible; may still land before `maxTime` | Reconciled from the journal |
| Account removed, downgrade, re-import | Older build may restore the excluded index | Exclusion remains; the restored account stays |
| Backend adds Stellar | No change to legacy routes or catalogs | n/a |

| Repository | Roll back or disable when | Mechanism |
| --- | --- | --- |
| owllet-core | Vector, property or fixture mismatch; signing review finding | Do not tag; adapter keeps the previous pin |
| fomowl_wallet | Signing failures, journal fail-closed events, crash regression, verification error reports | `stellarEnabled=false`; full binary release for fixes |
| backend | Verification errors, provider errors, lease anomalies, merchant regressions | `stellarEmergencyShutdown=true`, or remove the sub-scope registration in a release |

## Localization, accessibility and user authentication

All Stellar strings are `stellar*` keys in `app_en.arb`. All eight languages are complete before `beta`; a CI check compares ARB key sets (R21.1–21.3). `widgets/stellar_ltr_text.dart` wraps addresses, memos and amounts in left-to-right isolates and chunks addresses for screen readers (R21.4–21.6). States and errors use icons plus text (R21.7). Every gateway code and `StellarMismatch` field maps to a message and action (R21.9). Signing goes through `SensitiveAccessGuard.verify` (`lib/utils/sensitive_access_guard.dart`) in `stellar_signing_coordinator.dart` (R3.9); export uses the existing export flow (R3.10).

## Security boundaries and threat model

| Threat | Mitigation | Requirements |
| --- | --- | --- |
| Backend substitutes transaction fields | Device builds; core verifies; gateway never builds | R15 |
| Network confusion | Network_ID inside the hash; gateway verifies on route network | R1.1, R1.9 |
| Signature over wrong bytes | Sign 32-byte hash only; self-verify; gateway re-verifies; negative fixtures | R15.17–15.20 |
| Duplicate payment after crash, timeout or replica race | Persist and attempt records before relay; identical-bytes retries; Submission_Lease; no replacement | R16 |
| Earlier attempt misreported as failed | Relay-history rule; finality needs positive evidence | R16.9, R16.35 |
| Signed envelope leak | Secure storage; short `maxTime`; gateway logs omit bodies and scrub envelopes | B12, R19.21 |
| Secret leak through logs or Sentry | Secret guard, key and pattern scrubbing, no body echo | R19.6, R19.21 |
| Counterfeit USDC | Pinned_Issuer plus gateway list | R8 |
| Unknown data shown as zero | Complete-or-unavailable; stale last-known values | R19.22, R19.23 |
| Late discovery reply restores a removed account | Save guard re-checks under lock | R18.31 |
| Gateway lies about `not_found`, trustline, sequence or reserve | On-ledger failure with fee only, no funds moved | R9.8, R10, R16 |
| Gateway hides SEP-29 flag | Not fully mitigable; acknowledgement for unflagged memo-less payments | R12.6 |
| Case mismatch locks users out | EVM identity normalized before session check | R19.17 |
| Maintenance blocks reconciliation | Pure path policy with explicit allowlist | R19.19, R19.20 |
| Redis absent or down | Process-scope lease; byte-identical verified relays execute at most once; scope reported in metrics | R16.37, R16.38 |
| Public provider quota exhausted by shared egress | Outbound budget, shared caches, coalescing, `unavailable` with Retry-After | R20.13, R20.14 |
| Device clock manipulation | `maxTime` from ledger close time | R15.9 |
| Downgrade misreads Stellar data | Dedicated stores | R4.8, R22.9, R22.10 |

## Error handling

- Core errors are typed and cross FRB as `{code, field}`. Raw strings are never shown.
- Every classification failure maps to an unknown state, never a negative fact (R5.5, R18.5, R16.8).
- Incomplete account data is `unavailable`; the app shows stale last-known values with their time (R19.22, R19.23).
- Provisioning failures are per wallet with retry (R4.10).
- Journal write failures abort before any relay (R16.4).
- Middleware rejections with legacy bodies are mapped by status and `Retry-After`.

## Testing Strategy

### Test layers

| Layer | Repository | Tools | Properties |
| --- | --- | --- | --- |
| Core unit, vectors, properties | owllet-core | `cargo test`, `proptest` (proposed), 256 cases | 1, 2, 6, 7, 8, 12, 18, 19, 22, 23 |
| Core feature matrix | owllet-core | Build matrix above | Smoke |
| Bridge | fomowl_wallet/rust | `cargo test` | DTO parsing examples |
| Dart pure modules | fomowl_wallet | `flutter test`, `glados` (proposed), ≥ 100 runs | 4, 5, 9, 10, 11, 13–17, 20, 21, 24–26, 30–32, 33 (app), 36, 37, 39, 43; cross-chain discovery regression examples (R26.19) |
| Dart FFI | fomowl_wallet | Real native library (Bitcoin precedent) | Seal, open, sign, lock |
| Widgets and goldens | fomowl_wallet | Goldens, semantics, RTL, text scale | Examples |
| Backend pure and model | backend | `cargo test`, `proptest` | 3, 7 (gateway), 10 (gateway), 27, 28, 29, 33 (gateway), 34, 35, 38, 40, 41, 42, 44, 45, 46 |
| Backend integration | backend | Loopback Horizon and RPC providers (`TcpListener` precedent), Redis test double with and without script support, no Redis | Lease scope, maintenance, emergency shutdown, redaction, auth, Horizon-only scenarios |
| Contract | Both | Conformance fixtures in `tests/fixtures/stellar/acceptance/contract/` (both repositories), checked against `openapi.yaml` by `validate-contract.mjs`; `docs/contracts/stellar/v1/fixtures` is illustrative only | Every endpoint, error and freshness case |
| Independent acceptance | Kiro | `@stellar/stellar-sdk` 17.5.0 fixtures with provenance (`@stellar/stellar-base` is deprecated) | R26.1–26.12 |
| Durability | fomowl_wallet | Device tests on Android and iOS | Journal kill-during-write, bounds, restart |
| Modularity | All | Size report, import-boundary check, filename check | R25.11–25.15 |

### Scenario matrix added by this revision

| Area | Scenarios | Owner |
| --- | --- | --- |
| Discovery concurrency | Late provider reply after removal, after lock, after reset, after re-import; exclusion added during a scan; Stellar and EVM both failing on one index then each resolving; saved account with missing Stellar record | Codex (tests), Kiro (fixtures) |
| Submission coordination | Two concurrent submits on two replicas with and without Redis; crash after relay; lost response; `TRY_AGAIN_LATER` with `Retry-After`; stale owner completion; Redis down at runtime; Redis double that fails the startup compatibility check | Antigravity |
| Public providers | Horizon-only configuration for every endpoint (R26.21); invalid override makes the network unavailable; existing Alchemy and Ankr keys produce the expected candidates; absent keys or failed probes fall through to SDF endpoints with no Stellar variables set; outbound budget exhaustion; provider 429 handling | Antigravity |
| Rollout and maintenance | Emergency_Shutdown blocks every route and stops app reconciliation; resume after shutdown; `full` maintenance allows only the reconciliation set (R26.20); testnet hidden in production builds | Antigravity, Codex |
| Cross-chain discovery regression | EVM, Solana, TRON and Bitcoin scans with and without removed accounts (R26.19) | Codex, Kiro |
| Finality | `txBAD_AUTH` on a first relay versus after a timeout; `txTOO_LATE` without coherent sequence evidence; failed superseding transaction; late failure from `needs_review`; exhausted five-page lookup; crash from `pending` at each point | Codex (state machine), Kiro (traces) |
| Journal capacity | Active bound reached with open entries; terminal archive eviction order; compaction preserving hash and outcome; write failure before relay | Codex |
| Backend integration | EIP-55 mixed-case identity authorizes; G, M, envelope and memo bytes unchanged; submit refused when transfers disabled; read-only and full maintenance matrix; redaction of synthetic S-key, envelope and memo in logs, Sentry and error bodies | Antigravity |
| Data completeness | Horizon down with RPC up returns `unavailable`; app shows stale values, never zero; balances load without history | Antigravity, Codex |
| Build | Core matrix including `stellar` only and `stellar,solana` | Codex |

### Independent fixtures (Kiro)

| Set | Contents | Gate |
| --- | --- | --- |
| `derivation/` | SEP-0005, MetaMask cross-check, index bounds | Before implementation |
| `envelopes/` | Six operations with payload hex, hash, envelope, signature | Parallel implementation |
| `negative-network/` | Wrong network, envelope-hash, payload-signature, wrong hint, altered limit, extra op, op source, v0, fee-bump, ledger bounds, min seq, extra signers, missing `maxTime` | Parallel implementation |
| `memo/`, `reserves/`, `contract/` | As before plus `in_flight`, `class`, `scanExhausted`, `completeness`, `account-sequence` | Parallel implementation |
| `discovery/` | R26.7 plus concurrency traces | Testnet |
| `submission/` | R26.8 plus relay-history and lease traces | Testnet |
| `assets/`, `compatibility/` | As before | Testnet |

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system, essentially a formal statement about what the system should do. Properties serve as the bridge between human-readable specifications and machine-verifiable correctness guarantees.*

### Property 1: Network-bound hash

*For any* valid intent and either network, the Signature_Payload begins with SHA-256 of that network's passphrase followed by `ENVELOPE_TYPE_TX`, the Transaction_Hash equals SHA-256 of the payload, and the same body hashes differently on pubnet and testnet. Any other passphrase is rejected.

**Validates: Requirements 1.1, 1.2, 15.16, 15.17**

### Property 2: Signature over the Transaction_Hash

*For any* key and valid intent, the Decorated_Signature verifies over the 32-byte hash, does not verify over the payload bytes, and has a hint equal to the last 4 bytes of the public key.

**Validates: Requirements 15.18, 15.19, 15.20**

### Property 3: Gateway network and hash verification

*For any* key, valid single-operation transaction and network N, an envelope signed for N passes `envelope_verify` on N with the core's hash, and the provider mock receives identical bytes. On the other network, or with a different expected hash, it fails and the provider mock receives no call.

**Validates: Requirements 1.9, 1.10, 16.22, 16.23**

### Property 4: Family codec

*For any* token, decoding returns the named family for the five known names, EVM for null, empty or all-digit tokens, and rejection otherwise. Encoding then decoding a known family is the identity.

**Validates: Requirements 1.6, 1.7, 1.11**

### Property 5: Network-scoped state

*For any* interleaved writes on pubnet and testnet for the same address and identity, reads on one network return only that network's writes.

**Validates: Requirements 1.3, 17.8**

### Property 6: Derivation equivalence

*For any* seed of 16–64 bytes and index below 2^31, the core's G-address equals that of an independent test-only SLIP-0010 reference at `m/44'/148'/index'`.

**Validates: Requirements 2.1, 2.2**

### Property 7: StrKey round trip and corruption detection

*For any* key and u64 ID, G and M encodings decode to the original values, the QR payload decodes to the same string, and any single-character substitution fails to decode, in both the core and the gateway.

**Validates: Requirements 2.6, 2.8, 13.1, 13.8, 19.5**

### Property 8: Vault binding and tamper resistance

*For any* seed, index and wrapping key, seal then open succeeds for the bound address and fails for another address, another key, or any single-byte change.

**Validates: Requirements 3.1, 3.4, 3.5**

### Property 9: Provisioning idempotence and legacy isolation

*For any* sequence of provisioning calls, restarts and interruptions, the stored record never changes after the first success, and the legacy family map, family list and active network key never hold Stellar values.

**Validates: Requirements 4.3, 4.8, 22.10**

### Property 10: Activation classification

*For any* lookup outcome and balance, `found` yields `active`, `not_found` with a ledger yields `unactivated`, failures yield `activation_unknown` and never `unactivated`, and no provider failure produces a gateway `not_found`.

**Validates: Requirements 5.1, 5.2, 5.3, 5.4, 5.5, 5.6, 5.11**

### Property 11: Reserve and spendability model

*For any* balances, liabilities and counts, Minimum_Balance and Spendable_XLM equal an arbitrary-precision reference; spendable lies between zero and the balance; zero yields `reserve_only`; stale or incomplete data yields `spendability_unknown`.

**Validates: Requirements 7.1, 7.2, 7.7, 7.10**

### Property 12: Amount round trip

*For any* stroop value from 1 to `i64::MAX`, format then parse is the identity; strings with more than 7 decimals, zero, negative or overflowing values are rejected.

**Validates: Requirements 7.4, 7.5, 7.6, 19.10**

### Property 13: Asset verification

*For any* asset, network and gateway list, the asset is verified exactly when it equals the Pinned_Issuer and is listed; USDC with another issuer is never verified; unverified assets cannot be trusted or sent from any input source.

**Validates: Requirements 8.1, 8.2, 8.4, 8.5, 8.15, 10.2**

### Property 14: Receive predicate

*For any* account state, USDC is receivable exactly when the account is active, the trustline authorized and capacity positive; XLM is receivable exactly when the account is active.

**Validates: Requirements 6.4, 6.5, 6.9, 8.9, 8.10**

### Property 15: Operation selection

*For any* destination, asset, evidence, freshness and memo, the selector returns CreateAccount only for a fresh `not_found` G destination with XLM and a fresh reserve, Payment only for a fresh `found` base account, and a block otherwise; the memo never changes the result.

**Validates: Requirements 9.1, 9.2, 9.3, 9.5, 13.5**

### Property 16: Send gate

*For any* intent, account state, destination evidence and fee, the gate allows exactly when every listed condition holds and returns a distinct reason for each failing condition.

**Validates: Requirements 8.8, 8.12, 8.13, 9.4, 9.10, 9.11, 10.3, 10.4, 10.5, 10.6, 10.7, 10.8, 10.9, 10.10, 14.7, 15.14**

### Property 17: Reconfirmation on change

*For any* confirmed intent and refreshed evidence, any change in operation, memo-gate result or signed field invalidates the confirmation; otherwise the signed fields equal the confirmed fields.

**Validates: Requirements 9.7, 9.9, 12.8**

### Property 18: Memo round trip

*For any* valid memo, parsing its canonical display returns it, XDR encode then decode returns it, text bytes are unchanged, and the type never changes.

**Validates: Requirements 11.1, 11.3, 11.6, 11.7, 11.11, 11.13, 11.17, 13.11, 17.4**

### Property 19: Memo validation

*For any* string, text is accepted exactly at ≤ 28 UTF-8 bytes, ID exactly for ASCII digits up to 2^64−1, hash and return exactly for 64 hex characters.

**Validates: Requirements 11.4, 11.5, 11.8, 11.12, 11.18**

### Property 20: Memo source merge

*For any* sources, the merge returns the shared memo when all are equal and a conflict otherwise; an M destination with any memo other than `none` is rejected.

**Validates: Requirements 11.15, 13.6**

### Property 21: SEP-29 memo gate

*For any* destination kind, flag, freshness and memo, the gate matches the decision table.

**Validates: Requirements 12.2, 12.3, 12.4, 12.5, 12.6, 12.7**

### Property 22: Build, sign and decode round trip

*For any* valid intent, the decoded envelope has exactly one operation, no operation source, finite time bounds only, and every field equal to the intent.

**Validates: Requirements 10.1, 11.14, 13.2, 15.2, 15.3, 15.15**

### Property 23: Verifier rejects every mutation

*For any* valid intent and any single field mutation, verification fails and names the field.

**Validates: Requirements 15.4, 15.5, 15.6, 15.7, 15.8, 15.9, 15.11, 15.12, 15.13**

### Property 24: Submission state machine safety

*For any* trace of confirmations, crashes at every point, restarts, relay results, observations and lookups against the journal model: at most one envelope per Intent_ID; a persisted entry and attempt record precede every relay; relays use identical bytes and at most 4 attempts before `maxTime`; the lock is held exactly while a pending, submitted, unknown or rejected entry is not proven inert; terminal outcomes require their positive evidence; expiry requires one coherent observation; auth-class rejections after an Uncertain_Relay are non-definitive; a non-inert rejected entry moves to confirmed or failed on later evidence; an exhausted lookup never yields a terminal outcome.

**Validates: Requirements 16.1, 16.2, 16.3, 16.5, 16.6, 16.7, 16.8, 16.9, 16.10, 16.11, 16.12, 16.13, 16.14, 16.15, 16.16, 16.28, 16.29, 16.32, 16.34, 16.35**

### Property 25: Journal capacity and compaction

*For any* sequence of inserts, transitions and prunes: open entries are never evicted; new transactions are refused when the active bound is reached; compaction keeps hash, sequence, summary, outcome and terminal time and drops envelope bytes; pruning removes only terminal records past retention or the oldest terminal records over the archive bound.

**Validates: Requirements 16.19, 16.20, 16.36**

### Property 26: Duplicate intent warning

*For any* new intent and journal, the warning is required exactly when a same-source entry in `unresolved`, `needs_review` or non-inert `rejected` matches destination, asset and amount.

**Validates: Requirements 16.30**

### Property 27: Gateway result mapping

*For any* provider responses and coverage, `not_found` status never maps to `failed` or `rejected`; failures map to `unavailable`; `no_activity_proven` needs full coverage and the operator assertion; coverage-limited complete answers map to `no_activity_in_coverage`; an exhausted sequence scan maps to `not_found_in_coverage`.

**Validates: Requirements 16.26, 18.3, 18.4, 18.5**

### Property 28: Fee floor

*For any* provider fee statistics, returned per-operation fees are at least the network minimum.

**Validates: Requirements 14.2**

### Property 29: Submission lease

*For any* interleaving of concurrent submits across replicas, replica crashes, lease expiry, stale-owner completions and provider outcomes: at most one relay is in flight per network and hash; stable outcomes (`accepted`, `malformed`) are returned without a provider call; transient, ambiguous and auth-class outcomes leave no lease, so a later relay can proceed; a stale owner never changes the record. With the shared store absent, unreachable or failing the startup check in a replicated or unverified topology, every submit returns `STELLAR_COORDINATION_UNAVAILABLE` and the provider mock receives no call, while reconciliation reads still succeed; in a verified single-process topology the same guarantees hold within the process; the store never changes from shared to process while running; and a ledger model executes each envelope at most once.

**Validates: Requirements 16.25, 16.37, 16.39, 16.40**

### Property 30: History merge idempotence

*For any* journal entries, terminal records and history pages, each `(transactionHash, operationIndex)` appears once and merging again yields the same result.

**Validates: Requirements 17.5**

### Property 31: Discovery index evaluation

*For any* evidence, positive evidence from any chain yields used; unused requires every result to be a definitive negative; a Stellar `unavailable` without other positive evidence yields pending; when legacy and Stellar both fail, both stay pending until each resolves.

**Validates: Requirements 17.11, 18.6, 18.7, 18.8, 18.33**

### Property 32: Scan model

*For any* evidence for indexes 0–19, saved set and exclusion set, the scan visits at most 20 indexes, stops only after 5 consecutive definitively unused indexes, never counts a pending, saved or excluded index toward that run, restores every currently existing Stellar account before the stop, never restores a saved or excluded index, keeps every pending index queued, and leaves the exclusion set unchanged. Resolving any pending index never requires the scan to visit a further index.

**Validates: Requirements 18.8, 18.12, 18.19, 18.25, 18.26, 18.27, 18.35**

### Property 33: No secret material crosses to the gateway

*For any* generated app flow, no gateway request contains a seed, mnemonic, S-StrKey, vault record or wrapping key; *for any* request containing such material, the gateway rejects it.

**Validates: Requirements 3.8, 18.18, 19.6**

### Property 34: Strict request and envelope shape

*For any* valid body with an extra field, the gateway returns `STELLAR_UNKNOWN_FIELD`; *for any* envelope that is not `ENVELOPE_TYPE_TX`, has more or fewer than one operation, an operation source, a non-time precondition or no finite `maxTime`, the gateway rejects it without a provider call.

**Validates: Requirements 19.4, 19.13**

### Property 35: Provider URL validation

*For any* URL, configuration accepts it exactly when it is HTTPS without user info, password, query or fragment.

**Validates: Requirements 20.2**

### Property 36: Rollout admission

*For any* combination of `stellarEnabled`, `stellarEmergencyShutdown`, `stellarTestnetEnabled`, build audience and capability availability, pubnet provisioning is admitted exactly when Stellar is enabled, not shut down and available, and testnet is shown exactly when it is also enabled for a Non_Production_Build.

**Validates: Requirements 1.5, 22.2**

### Property 37: Bidirectional isolation

*For any* address, memo or amount string, the wrapper adds left-to-right isolates and preserves the inner string.

**Validates: Requirements 21.5**

### Property 38: Unconfigured network keys

*For any* network key other than the configured Stellar keys, every Stellar route returns `STELLAR_NETWORK_UNSUPPORTED` without a provider call.

**Validates: Requirements 1.8**

### Property 39: Discovery save guard

*For any* interleaving of discovery replies with removal, vault lock, reset, re-import and exclusion changes, an account is saved only when, at save time under the wallet lock, the group exists, the run is current, the vault is unlocked and the index is not excluded.

**Validates: Requirements 18.31**

### Property 40: Maintenance and feature policy

*For any* maintenance mode, Stellar flag, transfers flag, emergency flag, method and Stellar path, `maintenance_policy::decide` returns the decision in the matrix: it never allows submit unless every flag permits it, never allows a path outside the read-only reconciliation set in `full` mode, and, when Emergency_Shutdown is active, allows nothing that reaches a provider.

**Validates: Requirements 19.18, 19.19, 19.20, 19.25**

### Property 41: Identity normalization only

*For any* EVM identity in any letter case and any Stellar request fields, authorization succeeds for the matching session, and the G-addresses, M-addresses, envelope bytes and memo values passed to services are byte-identical to the request.

**Validates: Requirements 19.17**

### Property 42: Redaction

*For any* synthetic S-StrKey, signed envelope and memo placed in requests, responses or errors, captured logs, Sentry events and error bodies contain none of them.

**Validates: Requirements 19.21**

### Property 43: Unknown never shown as zero

*For any* account view state with unavailable or stale fields, the view model presents them as unknown or stale last-known values, never as zero balances, absent trustlines or unused accounts.

**Validates: Requirements 19.23**

### Property 44: Complete or unavailable

*For any* combination of provider successes and failures, the gateway account response is either complete with every required field or `unavailable`, never complete with missing balances or trustlines.

**Validates: Requirements 19.22**

### Property 45: Outbound provider budget

*For any* sequence of incoming requests from any number of users, the number of requests the gateway sends to each Public_Provider in any one-second window never exceeds that provider's budget constant, and every request refused for budget returns `unavailable` with a positive `retryAfterSeconds` and makes no provider call.

**Validates: Requirements 20.13**

### Property 46: Shared cache

*For any* number of users requesting ledger, fee or asset data within one cache window, each provider receives at most one request per resource per window.

**Validates: Requirements 20.14**

### Property 47: Sequence lookup scan

*For any* sequence of at most five Horizon pages mixing requested-source, incoming, fee-bump and other-source records, successful or failed, and any target sequence: the lookup returns `found` exactly when a requested-source record has the target sequence; otherwise `passed_target` exactly when a requested-source record below the target appears before the scan ends; `oldest_record_reached` when a short page ends the history first; and `page_limit` with `scanExhausted: true` only after five full pages. `scannedMinSequence` equals the lowest requested-source sequence seen, or `null` when none was seen, and other-source records never change the outcome. The result matches `tools/stellar_fixtures/lib/sequence-scan.mjs`.

**Validates: Requirements 16.13, 16.41, 16.42**

### Property 48: Balances independent of history

*For any* combination of history, activity and sequence-lookup provider failures, truncation and coverage, the `/account` response and the balances the app displays are identical to those computed from the account and asset reads alone, and the gateway issues no history request while answering `/account`.

**Validates: Requirements 17.12, 19.26**

## Parallel delivery

```mermaid
flowchart LR
  C0["Shared_Contract v1 freeze<br/>(Kiro drafts; Codex + Antigravity accept)"]
  DEP["B6/B13 dependency review"]
  K1["Kiro: fixtures with provenance"]
  A1["Codex: owllet-core Stellar"]
  B1["Antigravity: gateway routes, services, middleware delegation"]
  C1["Codex: Flutter services, stores, discovery, journal"]
  C2["Codex: presentation"]
  INT["Codex: integration on testnet"]
  REV["Independent signing review"]
  TN["Testnet validation"]
  C0 --> K1
  C0 --> A1
  C0 --> B1
  C0 --> C1
  DEP --> A1
  DEP --> B1
  K1 --> A1
  K1 --> B1
  A1 --> C1
  C1 --> C2
  A1 --> REV
  B1 --> INT
  C2 --> INT
  REV --> TN
  INT --> TN
```

| Work | Owner | Depends on | Runs in parallel with |
| --- | --- | --- | --- |
| Contract freeze, including the v1 decisions in this revision | Kiro, Codex, Antigravity | This design and product-owner decisions | Gate |
| Dependency reviews (B6, B13, B17) | Codex, Antigravity | None | Everything before coding |
| Core modules and properties | Codex | Fixtures | All backend work |
| Gateway protocol modules (network, strkey, envelope_verify) | Antigravity | Contract, fixtures | All core and Flutter work |
| Gateway provider, account, history, status, sequence lookup | Antigravity | Contract | All core and Flutter work |
| Gateway submission lease and coordinator | Antigravity | Contract; Redis compatibility check (B19) for the shared store only | All core and Flutter work |
| Middleware delegation, redaction, maintenance policy, emergency shutdown | Antigravity | Contract | All core and Flutter work |
| Flutter codec change, stores, exclusions, save guard, cross-chain regression tests | Codex | Contract | Backend work; core signing work |
| Flutter pure policies and journal state machine | Codex | Contract | Backend work; core work |
| Flutter FRB integration, provisioning, signing | Codex | Tagged core | Backend work |
| Presentation and localization | Codex | Service interfaces | Backend work |
| Fixtures and checklist | Kiro | Contract | All |

Branches: `owllet-core` `feat/stellar-core` (Codex), `fomowl_wallet/` `feat/stellar-native` (Codex; Kiro only under its fixture, tool and docs paths), `backend/` `feat/stellar-gateway` (Antigravity; Kiro only under `tests/fixtures/stellar/acceptance` and as the single writer of `docs/contracts/stellar/v1/`, whose revisions Codex and Antigravity accept). Each repository uses its own worktree (R25.5). The backend contract implementation merges before the dependent mobile release (R25.8).

Each future task names its owning files, allowed integration edits in existing files, interfaces and focused tests (design review, modularity section).

Proposed feature-pipeline runs, not launched: `stellar-contract-v1` (Kiro), `stellar-core` (Codex), `stellar-gateway-protocol` (Antigravity), `stellar-gateway-services` (Antigravity), `stellar-gateway-submission` (Antigravity), `stellar-flutter-foundation` (Codex), `stellar-flutter-flows` (Codex), `stellar-flutter-presentation` (Codex), `stellar-integration` (Codex).

## Shared contract location

Authoritative: `backend/docs/contracts/stellar/v1/` (README, `openapi.yaml`, `errors.md`, `freshness.md`, `maintenance.md`, fixtures). Mobile copy: `fomowl_wallet/test/fixtures/stellar/contract-v1/` with `SOURCE.md` naming the backend commit. Spec copy: `fomowl_wallet/docs/stellar/spec/`.

## Technical blockers affecting the design

The authoritative table is in requirements.md. Items added or changed by this revision:

| ID | Blocker | Owner |
| --- | --- | --- |
| B6 | `stellar-xdr` 30.0.0 has no `curr` feature; it requires Rust 1.87. Reviewed in task 2.1 (Option A, 178.4 KiB isolated arm64 delta); integrated size, notices and RUSTSEC-2026-0620 scope remain | Codex |
| B13 | Backend `stellar-xdr` with `std` and `base64`, verified against Rust 1.100.1 | Antigravity |
| B14 | Sequence lookup is a bounded five-page Horizon scan; exhausted scans stay unresolved | Antigravity |
| B17 | `owllet-core` SLIP-10 is gated on `solana`; moving it to the new `ed25519` primitive feature must keep Solana output identical | Codex |
| B18 | Middleware 429 and 503 bodies are not `stellar.wallet.v1`; the client maps both | Codex, Antigravity |
| B19 | Existing Redis compatibility (service, Lua support, keyed expiry, latency, replica count) is unverified; the lease runs in process until the startup check passes | Antigravity |
| B20 | Pubnet uses Alchemy Stellar RPC and Ankr Horizon through the existing keys, with SDF's public Horizon as fallback (per-IP limit shared through the backend's egress address, no service-level agreement, one-year history). Capacity depends on plan limits, the outbound budget and caches | Antigravity; operational risk accepted under D8 |
| B24 | Confirm that Owllet's current Alchemy and Ankr plans include Stellar, how Ankr attaches the key to `stellar_horizon`, per-plan Stellar limits and compute-unit costs, and history retention | Antigravity |
| B21 | Journal durability on Android and iOS secure storage at the new bounds is unverified | Codex |
| B22 | Horizon-only capabilities to verify: `POST /transactions_async`, status by hash, a latest-ingested-ledger marker for a coherent sequence observation, data and trustline fields, root `history_elder_ledger` | Antigravity |
| B23 | SDF public Horizon is approaching end of life; a replacement Public_Provider or later paid or self-hosted option must be identified before retirement | Antigravity, product owner |

## Product-owner decisions

| ID | Decision (2026-12-26) | Where applied |
| --- | --- | --- |
| D8 (corrected) | Reuse existing provider credentials and accounts (Alchemy, Ankr), then free tiers and public endpoints; no dedicated Stellar keys, accounts or redundant configuration | KD9; Public provider routing; Configuration; R20.1, R20.10–20.16 |
| D17 | Discovery exclusions across all chains, with regression tests | KD11; Discovery save guard; R26.19 |
| D18 | Complete-or-unavailable account responses | KD14; API contracts |
| D19 | Authenticated read-only reconciliation during maintenance, with an emergency shutdown override | Maintenance and feature policy; R19.19, R19.20, R19.25 |
| D20 (corrected) | Reuse existing Redis and backend infrastructure; verify Redis compatibility before relying on it | KD13; Shared backend infrastructure; Coordination scope and Redis; R16.37, R16.38, R20.15; B19 |
| D10 | Simplified rollout (this revision, following the product owner's Solana and TRON direction) | KD17; Rollout |

Still open: the pubnet enable date (after R26.18 approval), the translation vendor (D11), sponsorship (D13, deferred), Circle issuer sign-off (B7) and the independent signing reviewer (B9).

Engineering choices open to review: `/health` folded into `/capabilities`; `/account-sequence`; `in_flight` submit status; 4 relay attempts; active journal of 32 entries and a terminal archive of 2,000 records for 90 days; SDF public Horizon budget of 3 requests per second.

## Future extension points

| Extension | Where it plugs in | Preconditions |
| --- | --- | --- |
| Signer rotation, hardware or other signers | New `StellarSigner` implementation; `authorized_signers` from ledger signers in the gateway; send-gate signer policy | Separate spec |
| Alternative authorization mechanisms | `SignerKey` enum variants; verifier and gateway take signer sets | Separate spec; not implemented now |
| Sponsored reserves | Sponsored intent type in the core verifier; consent screen | D13 approval, R23.4 |
| Fee bumps | Device signs inner transaction; gateway wraps; journal tracks both hashes | R23.6, journal schema v2 |
| Partial account responses | Contract v2 `completeness: partial` with per-section status | D18 revisit |
| Payments to issuers | Remove rejection behind a flag with burn warning | R23.7 |
| Claimable balances | Read-only route, then claim operation | D12 |
| Swaps and bridges | Path payment operation; existing backend swap provider pattern | Separate spec |
| Cash-in and cash-out | Centiiv `STELLAR` rail to the user's G-address after a verified trustline | Separate spec |
| Soroban, smart accounts | Separate core module; RPC simulation; auth-entry signing | Separate spec; not in this phase |
| dApp connectivity | SEP-0043 or WalletConnect; strict decode and display | Separate spec |
| Full-history or paid provider | New provider adapter (for example managed RPC and Horizon, or `stellar/wallet-backend`) behind `StellarDataProvider` | Capacity need; commercial approval |
| Staged percentage rollout | Add stage fields to `stellar_rollout_policy.dart` if a later release needs them | Product-owner request |

## Change log

### Design revision 7 (2026-12-26)

Source: Antigravity's conditional acceptance of Shared_Contract 1.0.0-draft.2 with Codex's edge case, and product-owner direction; requirements Revision 9; Shared_Contract 1.0.0-draft.3.

| Change | Sections |
| --- | --- |
| Sequence lookup includes failed transactions, compares only the requested source account, and reports `scanStop` with a nullable `scannedMinSequence` | Sequence lookup; Property 47 |
| Balances never wait on or change with history | Property 48 |
| Ankr Stellar RPC as an optional secondary pubnet candidate, gated by existing-key compatibility and free-tier access | Public provider routing; Configuration |
| `/account` never queries history; balances are independent of history loading | Public provider routing |
| Live deployment gates (B19, B24, live B22) separated from offline prerequisites in tasks.md | Delivery plan (tasks.md) |

### Design revision 6 (2026-12-26)

Source: Codex acceptance `fomowl_wallet/docs/stellar/contract-v1-codex-acceptance.md`; Antigravity reports `backend/docs/integrations/stellar-providers.md` and `backend/docs/stellar/dependency-review.md`; requirements Revision 8. No Shared_Contract wire change.

| Change | Sections |
| --- | --- |
| Gap rule: pending, saved and excluded indexes reset the consecutive unused run; resolution never extends the scan; catch-up uses the same rule | Per-index evidence; Property 32 |
| Coherent observation mechanism: `Latest-Ledger` header plus exact `GET /ledgers/{L}` on Horizon, `getLedgerEntries` plus `getLedgers(startLedger)` on RPC | Public provider routing |
| Coverage comes from the Horizon that served the read (Ankr about 90 days, SDF about 365 days) | Public provider routing |
| Horizon adapter never follows HAL `_links` | Repository layout |

### Design revision 5 (2026-12-26)

Source: Codex contract review `fomowl_wallet/docs/stellar/contract-v1-review.md`, applied in Shared_Contract revision 1.0.0-draft.2 and requirements Revision 7.

| Finding | Change | Sections |
| --- | --- | --- |
| 1. Schemas must enforce the prose | API contract notes point to discriminated schemas; `unknown.relayAttempted`, `in_flight.transactionHash`; corrected 503 account body; three new error codes | Versioned API contracts; Error codes |
| 2. Executable fixtures | Conformance fixtures bound to operation and status, validated by `validate-contract.mjs`; fixture SDK is `@stellar/stellar-sdk` 17.5.0 because `@stellar/stellar-base` is deprecated | Repository layout; Testing strategy |
| 4. Coherent observation and live minimum fee | `STELLAR_OBSERVATION_INCOHERENT`; fee floor is the fresh network minimum, not 100 stroops (R14.8, R14.9) | Transaction construction; Versioned API contracts |
| 6. Coordination | In-process lease only for a verified single-process deployment; otherwise `/submit` refuses relays with `STELLAR_COORDINATION_UNAVAILABLE` while reconciliation continues; no runtime downgrade (R16.37, R16.39, R16.40) | KD13; Coordination scope and Redis |

Findings 3 (payment evidence) and 5 (provider consistency) needed no design change: the design already matched them, and the contract text now does too.

### Design revision 4 (2026-12-26)

| Source | Change | Sections |
| --- | --- | --- |
| Corrected D8 | Endpoints derived from existing `ALCHEMY_API_KEY` (Stellar RPC) and `ANKR_API_KEY` (Horizon) with SDF fallback; candidate lists like the EVM helpers; no required Stellar variables; budget variable replaced by code constants; B24 added | KD9; Public provider routing; Configuration; Freshness and bounds; Property 45 |
| Corrected D20 | Shared backend infrastructure table; Redis, HTTP client, runtime config, metrics, Sentry and auth reused | KD13; Shared backend infrastructure |

### Design revision 3 (2026-12-26)

| Source | Change | Sections |
| --- | --- | --- |
| Product owner: Stellar_Core label and owllet-core conventions | `Stellar_Core` kept; core files renamed to flat `accounts/stellar*.rs`, `transactions/stellar_*.rs`, `signing/stellar.rs`, `stellar_session.rs`, `stellar_vault.rs`; function names prefixed `stellar` for parent re-exports; shared feature named `ed25519` after the existing `secp256k1` primitive layer; error styles follow `accounts/solana.rs` and `vault.rs`; bridge files mirror the Bitcoin adapter names and `stellar_error.rs` removed | Key decisions; owllet-core folder structure; Rust API; Bridge rules |
| D8 | Public_Providers only; Horizon-only default with optional free-tier RPC; fixed routing; public defaults; outbound budget and shared caches; coverage from Horizon root | Public provider routing; Configuration; Outbound budget; History |
| D17 | Decided across all chains with regression tests | Discovery save guard; Scenario matrix |
| D18 | Decided; unchanged design | API contracts |
| D19 | Maintenance matrix with an Emergency_Shutdown column; runtime field replaces the environment cutoff | Maintenance and feature policy |
| D20 | Redis optional; automatic store selection with a startup compatibility check; process scope otherwise; `STELLAR_COORDINATION_UNAVAILABLE` removed | Coordination scope and Redis; Property 29 |
| Simplified rollout | Three runtime fields; no stages, percentages, buckets or Stellar build audience; removed `ROUTE_*`, coordination-mode, single-replica and cutoff variables | Rollout; Configuration; Property 36 |
| New properties | Property 45 (outbound budget), Property 46 (shared cache), Property 40 extended with emergency shutdown | Correctness Properties |

### Design revision 2 (2026-12-26)

| Source | Change | Sections |
| --- | --- | --- |
| Product owner modularity rule | Added modularity principles, enforcement and exception register; reorganized all three folder structures by responsibility; split core transactions, Dart services and backend services | Modularity principles; Repository folder structure |
| Design review, modularity table | Core `transactions/stellar/` split; bridge limited to DTOs, handles and errors; Dart network split into transport, codecs and endpoints; journal split into pure state machine, evidence, store, codec, scheduler and reconciliation; exclusion store moved outside Stellar | Same |
| Design review 1 | Discovery save guard under the wallet lock before every save; no lock during I/O; per-chain pending evidence; resume provisioning for saved accounts; D17 flagged | Recovery state machines; Property 31, 39 |
| Design review 2, Addendum 1 §2–3 | Submission_Lease with owner-checked completion, stable-outcome cache only, strict Redis mode, `in_flight` status, 1 + 3 attempts | Backend submission coordination; Property 29 |
| Design review 3, Addendum 1 §8 | Inertness separate from finality; relay-history rule for auth-class codes; coherent expiry observation through `/account-sequence`; failed alternates and late failures; exhausted lookups stay unresolved; attempt records; compact terminal records; new capacity numbers; durability tests | Submission journal; Property 24, 25 |
| Design review 4, Addendum 1 §4–6 | EVM-only identity normalization; transfers gate; pure maintenance policy matrix; emergency cutoff; redaction; no-echo JSON errors; legacy middleware bodies mapped by the client | Backend sections; Property 40, 41, 42 |
| Design review 5, Addendum 1 §7 | Complete-or-unavailable account responses; stale last-known display; balances independent of history; one operation and finite time bounds at core and gateway; client budgets aligned with per-wallet limits | API contracts; Property 43, 44 |
| Design review 6, Addendum 1 §9 | `stellar-xdr` features corrected (no `curr`); `slip10` feature split; build matrix; pre-pin checks | Rust dependency configuration |
| Antigravity investigation | Provider capability routing (RPC exact keys cannot enumerate trustlines; no SDF mainnet RPC); module names; `/health` reconciled into `/capabilities`; per-wallet rate limits; history options | Backend sections; History strategy |
| Product owner signer rule | `StellarSigner` interface and `authorized_signers` parameter; no post-quantum, smart-account or sponsorship work | Rust API; Future extension points |
| Kiro | KD4 clarified: independent codec validation comes from non-Rust fixtures | Key decisions; Independent fixtures |
