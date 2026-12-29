# Stellar design review and handoff

Scope is Revision 3 of the requirements, Kiro's design and Antigravity's backend investigation. This is a review note. Revise the design before freezing the contract or assigning implementation tasks. No provider, dependency, rollout or release is approved here.

## Modular implementation rule

Keep each hand-written production module focused on one responsibility. Existing shared entry points may register, dispatch or delegate. Keep Stellar rules, persistence, transport and widgets in their own modules. Avoid duplicating business logic across screens, the bridge and services. Reuse the application's navigation, theme and UI components. No unrelated rewrites of existing services.

| Owner | Boundary | Proposed split |
| --- | --- | --- |
| Codex, core | `src/transactions/stellar/` | Replace the proposed single `stellar.rs` with `mod.rs` for exports, `intent.rs`, `builder.rs`, `payload.rs`, `envelope.rs`, and `verify.rs`. Signing handles and vaults remain separate. Keep the classic Ed25519 implementation behind a typed signer interface without introducing speculative algorithms. |
| Codex, bridge | `rust/src/api/stellar_*.rs` | DTO conversion, opaque handles and typed errors. No independent transaction builder or balance logic. Regenerate bindings mechanically. |
| Codex, Flutter | `lib/services/stellar/` | Group by account, discovery, assets, transfers, submission and network. Separate HTTP transport and budgets from endpoint-specific adapters. Separate pure submission state transitions from journal persistence, retries and scheduling. Keep the cross-chain exclusion store outside Stellar. |
| Codex, presentation | `lib/screens/wallet/stellar/` | Compose focused screens, view models and reusable widgets. Keep network calls, ledger math, serialization and signing decisions outside widgets. |
| Antigravity | `backend/src/routes/blockchain/stellar/` | Registration, typed request/response mapping, authentication and narrow handlers. Keep `networks.rs` limited to sub-scope registration. |
| Antigravity | `backend/src/services/stellar/` | Separate provider capabilities, RPC/Horizon adapters, account/preflight, history, envelope validation, relay deduplication, status and sequence lookup. Keep provider I/O out of the verifier. |
| Kiro | Independent fixtures | Separate fixture generation from production logic. Pin the independent SDK and record provenance. A second consumer of the same Rust XDR crate does not constitute independent codec validation. |

Each proposed task should name its owning files, allowed integration edits, interfaces and focused tests. Flag new hand-written files over 300 lines for a cohesion review. Split by responsibility or document why the file belongs together. This is a review trigger, not a hard cap. Exclude generated code, fixtures, translations and pre-existing file length. Do not create large catch-all helpers or split cohesive code merely to meet a line count.

## Changes before contract freeze

1. **Recovery and concurrent removal** — Design lines 515–559. Reading exclusions once per scan is unsafe. Recheck the group, scan generation, current wallet list, lock state and latest exclusion under the wallet lock immediately before every save, including catch-up and rechecks. Do not hold it during network I/O. Keep unresolved evidence for other chains when Stellar and another chain fail together. A saved row with unfinished provisioning must resume initialization. Test late provider replies after removal, lock, reset and re-import. Confirm D17 applies across families before changing legacy behavior.

2. **Submission retries and replicas** — Design lines 849–859 and 930–941, backend report H and M. Neither a ten-minute response cache nor a bare Redis SET NX can both coordinate replicas and support retries. Specify an atomic short in-flight lease, owner-checked completion, result state and expiry. Bind to network and expected hash after validation. Cache stable outcomes only. Timeouts and retryable errors must allow bounded same-byte relay after reconciliation. Define Redis failure behavior and prevent local fallback from being treated as cross-replica coordination. Test simultaneous requests, crash after relay, a lost response, provider retry advice and Redis outage. Clarify initial attempt plus retry count.

3. **Finality and journal** — Design lines 787–860. Separate evidence an envelope can no longer execute from evidence of what actually happened. A later authorization failure does not prove an earlier attempt failed. Revisit txBAD_AUTH, txBAD_AUTH_EXTRA and txNOT_SUPPORTED after an uncertain relay. Require positive evidence before reporting a final result. Cover failed alternate results and late failures from needs-review. Require a ledger observation beyond expiry with coherent sequence evidence. An incomplete five-page lookup stays unresolved. Include crash recovery from pending. At 256 entries retained 30 days, nine finalized sends per day can fill the journal before pruning. Specify compact terminal records, capacity and secure-storage durability tests. Never evict unresolved entries or submit after a failed journal write.

4. **Backend integration** — Normalize only the validated EVM session identity for the existing auth helper. Preserve Stellar StrKeys and memo values exactly. Block submission when transfers are disabled. Explicitly reconcile maintenance and rollout policy for authenticated read-only POST endpoints, including account, transaction and sequence lookup. Preserve global emergency shutdown semantics. Redact signed envelopes, memos, secrets and request bodies in logs, traces, Sentry and errors. Test middleware and telemetry with synthetic data.

5. **Data completeness** — Resolve the design's 503 response versus the report's proposed partial account response. If partial reads are supported, mark completeness per field with observed ledger and freshness. Use verified fields for display only until required evidence is complete. Unknown balances must never appear as zero, missing trustlines or unused accounts. Do not block balance display on loading history. Require exactly one allowed operation and finite time bounds at both core and gateway. Align client budgets with gateway limits and Retry-After. Keep provider choice open.

6. **Build and validation** — The published [stellar-xdr 30.0.0 metadata](https://crates.io/api/v1/crates/stellar-xdr/30.0.0) lists std and base64, without curr. Correct the proposed feature list and validate the actual dependency graph before pinning. The existing `owllet-core/src/accounts/derivation/mod.rs` gates both the SLIP-10 module and re-export on Solana. Check parent feature gates and dependencies. Require Stellar-only, Solana-only, combined and existing default builds.

## Handoff

Kiro should update design.md and its property/fixture matrix against these cases, flag any required requirements changes for review and identify the contract decisions still open. Antigravity should reconcile its report with the draft contract, especially provider coverage, errors, idempotency and maintenance. Keep one authoritative contract in the backend repository. Do not start implementation or run feature pipelines during this review.
