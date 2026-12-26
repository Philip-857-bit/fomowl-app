# Stellar backend review — correction commit b9bcbcd

Reviewer: Kiro (independent validation). Date: 2026-12-26.
Reviewed: backend `feat/stellar-gateway` commit `b9bcbcd`, the corrections for findings B-1 to B-11 in `backend-review-28a8cad-2fdc404.md`.
Method: source inspection only (no backend compile, to avoid running alongside core builds on a memory-limited machine).
Result: B-1 to B-9 are addressed in source. Two issues remain open (R-1, R-2 below). No backend task and not Checkpoint 8 is marked complete.

Frozen contract: no frozen path changed since `3cae3be`; the `openapi.yaml` blob is still `08e8df14b3a416e22ca379c1b192e7a1ef0a9ef0`.

## Findings addressed

| Finding | Correction in b9bcbcd | Status |
| --- | --- | --- |
| B-1 probes never run; unprobed candidates active | `StellarDeps::from_app` runs probes at startup; `start_probe_refresher` reruns every 600 s; eligibility requires `Some(&ProbeStatus::Pass)` | Fixed, except R-1 |
| B-2 submit without coherent ledger check | `coordinate_submit` verifies offline, checks lease store availability, reads `latest_ledger()` and re-verifies with its close time | Fixed, except R-2 |
| B-3 lenient account parsing | `parse_account` requires `asset_type`, both authorization flags for trustlines, both liabilities, a native balance, a thresholds object with all three thresholds, and range-checks `u8` and `u32` fields | Fixed |
| B-4 page-size test used parsed records | `ProviderTxPage.raw_record_count` keeps the raw count; malformed records for the requested source fail closed; malformed records proven to belong to another source are skipped without changing the count | Fixed |
| B-5 per-request HTTP client | Reuses `routes::blockchain::shared_http_client()` | Fixed |
| B-6 observed ledger could precede the included ledger | Transaction lookup runs first; the observed ledger is `max(coverage.to_ledger, rec.ledger)`; an observation below the record's ledger returns `ObservationIncoherent` | Fixed |
| B-7 budget exhaustion mapped wrongly | Maps to `SubmitOutcome::DataError(BudgetExhausted)` (503) | Fixed |
| B-8 XDR depth limit | `xdr_limits` with depth 32, also used for `TransactionResult` decoding | Fixed |
| B-9 body limit not streamed | `StellarBody` extractor stops at 16,384 bytes and returns the `STELLAR_PAYLOAD_TOO_LARGE` envelope | Fixed |
| B-10, B-11 | Documented in `docs/integrations/stellar-providers.md` and `docs/stellar/ci-regression-validation.md` | Documented |

## Open issues (blocking Checkpoint 8)

- **R-1 Ankr RPC eligibility.** The RPC probe calls only `getNetwork` and compares the passphrase. `stellar-providers.md` requires `getNetwork` then `getHealth` (`status == "healthy"`) before the Ankr candidate is eligible. `rpc_adapter.rs` has a `getHealth` call, but the probe in `provider.rs` does not use it.
- **R-2 Expired envelopes accepted.** `verify_signed_envelope` checks `max_time.saturating_sub(close_time) > 300`. When `maxTime` is at or before the observed close time the subtraction is 0, so an expired envelope passes and is relayed. The gateway must reject `maxTime <= closeTime`.

Antigravity has uncommitted work in the backend tree touching `envelope_verify.rs`, `provider.rs`, `rpc_adapter.rs` and their tests. It was not reviewed here; review it once it is committed.

## Notes (non-blocking)

1. For `not_found` and `pending`, the observed ledger is now read after the lookup, so the response can name a ledger later than the one the lookup actually saw. `not_found` is never terminal and expiry uses the ledger and account-sequence evidence (design R16.12), so this does not change any outcome. Consider reading the observation before the lookup for those two results.
2. When RPC returns the record, coverage comes from RPC while the observed ledger header comes from a Horizon `ledger_by_sequence` read. If Horizon has not yet ingested that ledger, the call fails with 503 (fail closed). That is acceptable; record it in the provider notes.

## Evidence still required from Antigravity

- `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test --locked`, `cargo audit`.
- Regression tests for R-1 and R-2.
- Confirmation that merchant, Centiiv and Bitcoin behavior is unchanged.
