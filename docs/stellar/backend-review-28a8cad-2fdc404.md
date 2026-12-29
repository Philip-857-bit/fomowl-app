# Stellar gateway source review — backend commits 28a8cad and 2fdc404

Reviewer: Kiro (independent validation). Date: 2026-12-26.
Method: source inspection only, as requested, to avoid concurrent Rust compilation. No backend build or test was run by Kiro.
Status: **not verified for completion.** No backend task or Checkpoint 8 is marked complete until full backend regression evidence (`cargo fmt`, `clippy -D warnings`, `cargo test --locked`, `cargo audit`) is recorded.

## Confirmed by inspection

- Frozen contract untouched: no changes under `docs/contracts/` or `tests/fixtures/` since `3cae3be`; `openapi.yaml` blob is still `08e8df14…`.
- `check_module_size.py --base 3cae3be`: 36 new production modules, all at or under 300 lines.
- `acceptance_fixture_tests.rs` reads Kiro's canonical and negative-network fixtures from `tests/fixtures/stellar/acceptance/`.
- Envelope verification order and shape rules match design "Envelope verification" (size, decode without trailing bytes, `ENVELOPE_TYPE_TX`, Ed25519 source, one operation, no operation source, CreateAccount/Payment/ChangeTrust, `PRECOND_TIME` with finite `maxTime`, hash, hint-matched `verify_strict`).
- Coordination fails closed: Redis is used only after the Lua/owner-release probe; otherwise `UnavailableLeaseStore`. Runtime Redis errors return `Unavailable`; `ProcessLeaseStore` is never selected. `/submit` returns `STELLAR_COORDINATION_UNAVAILABLE` before any relay.
- Accepted without ledger metadata returns `unknown` with `relayAttempted: true`; only `malformed` is cached; other rejection classes release the lease.
- Coherent observations use `Latest-Ledger`, `last_modified_ledger <= L` and exact `GET /ledgers/{L}`; the RPC path uses `latestLedger` plus an exact ledger lookup.
- `/account` reads account, exact ledger and issuer flags only (R19.26).
- Sequence lookup requests `include_failed=true`, compares only the requested source account, and reports `scanStop` with nullable `scannedMinSequence`.
- Maintenance matrix and precedence match `maintenance.md`; legacy bodies match B18; redaction covers S-keys and XDR envelopes in logs and Sentry text.
- Request DTOs use `deny_unknown_fields`; secret-material guard runs before deserialization; only the EVM identity is normalized.

## Findings for Antigravity

| # | Severity | Finding | Reference |
| --- | --- | --- | --- |
| B-1 | High | Startup capability probes never run in production. `run_probes()` is called only in tests, and an unprobed candidate defaults to `Pass`, so every configured candidate (including keyed Ankr Horizon and the optional Ankr Stellar RPC) is used without the passphrase probe. Call the probes at startup and on the refresh cycle, and treat unprobed candidates as inactive. | providers.md "Candidate lists", "Credential and request rules" 3; R20.17; `provider.rs`, `config.rs::select_active` |
| B-2 | High | The gateway never enforces the 300 s Validity_Window: `coordinate_submit` calls `verify_signed_envelope(..., None)`, so the check is skipped on the real `/submit` path. The fixture case `validity_window_exceeds_maximum` passes only because the unit test supplies the close time. Pass a fresh observed ledger close time. | freshness.md "Validity_Window … enforced in envelope_verify.rs"; negative-network fixture; R15.9 |
| B-3 | Medium | `/account` presents missing fields as zero or defaults: `subentry_count`, `num_sponsoring`, `num_sponsored`, thresholds and liabilities default to 0, and missing `is_authorized` flags become `unauthorized`. These feed Minimum_Balance and Spendable_XLM. A missing field must make the read unavailable. | D18, R19.22, Property 44; `horizon_parse.rs::parse_account` |
| B-4 | Medium | Sequence lookup drops records that fail to parse (`filter_map`) and counts parsed records against the 200-record page size. A malformed record on a full page reports `oldest_record_reached` too early, and a malformed requested-source record can hide the target. Count raw records and fail the lookup on an unparseable requested-source record. | R16.42, Property 47; `horizon_adapter.rs::transactions_page`, `sequence_lookup.rs` |
| B-5 | Medium | A separate `reqwest::Client` is built for Stellar in `main.rs`, while `stellar-providers.md` §8 states the shared client is reused. | R20.15, design "Shared backend infrastructure" |
| B-6 | Low | `/transaction` reads `observedLedger` before the status lookup, so a transaction included in a later ledger can be reported with `ledger` greater than `observedLedger.sequence`, which the contract validator rejects. Observe the ledger after the lookup. | contract semantic invariant `transaction_success_after_observed_ledger`; `status_reconciler.rs` |
| B-7 | Low | Submit budget exhaustion returns `unknown` with `relayAttempted: false` instead of `503 STELLAR_PROVIDER_UNAVAILABLE` with `Retry-After`. Both are safe for the client, but errors.md assigns budget exhaustion to the 503 code. | errors.md, R20.13 |
| B-8 | Low | XDR decoding sets only a length limit. Add an explicit depth limit, as the core dependency review requires ("explicit size/depth bounds"). | `envelope_verify.rs`; owllet-core `docs/stellar-dependency-review.md` |
| B-9 | Low | Bodies above the actix payload limit (16 KiB + 1 KiB) are rejected by actix with its own 413 body instead of `STELLAR_PAYLOAD_TOO_LARGE`. Clients map by status, but the body is not `stellar.wallet.v1`. | errors.md 413 |
| B-10 | Info | An account with a liquidity-pool share trustline has no `asset_code` and always returns 503. Safe, but such accounts can never load. Needs a decision on how pool shares are represented. | R8.14 |
| B-11 | Info | `fee_stats` maps economy/normal/priority to `fee_charged` p10/p50/p90. The contract leaves the mapping unbound until compared with captured responses; keep it advisory. | README "Gates After Freeze" |

## Evidence still required for Checkpoint 8

Full backend regression run recorded by Antigravity: `cargo fmt --all -- --check`, `cargo clippy --all-targets --all-features --locked -- -D warnings`, `cargo test --locked` (including `acceptance_fixture`, properties 3, 27–29, 40–48 and the integration tests), `cargo audit`, and confirmation that merchant, Centiiv and Bitcoin behavior is unchanged.