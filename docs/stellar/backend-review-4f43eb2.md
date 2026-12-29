# Stellar backend review — commit 4f43eb2

Reviewer: Kiro (independent validation). Date: 2026-12-26.
Reviewed: backend `feat/stellar-gateway` commit `4f43eb2`, the corrections for open issues R-1 and R-2 in `backend-review-b9bcbcd.md`.
Method: source inspection only (no backend compile while core builds run on a memory-limited machine).
Result: R-1 and R-2 are fixed in source with regression tests. No backend task and not Checkpoint 8 is marked complete, because the regression evidence is still missing.

Frozen contract: no file under `docs/contracts` changed since `3cae3be`; the `openapi.yaml` blob is still `08e8df14b3a416e22ca379c1b192e7a1ef0a9ef0`. The backend tree is clean.

## R-1 Ankr RPC eligibility — fixed

- The RPC probe now calls `getNetwork` and, for the `AnkrRpc` slot only, then `health_coverage()` (`getHealth`). A wrong passphrase gives `WrongNetwork`; an unhealthy or failed `getHealth` gives `Unavailable`. This matches `providers.md` line 23.
- `health_coverage` requires `status == "healthy"`, `oldestLedger` in `1..=u32::MAX` and `latestLedger >= oldestLedger`.
- Test `ankr_rpc_probe_requires_get_network_and_healthy_get_health` covers healthy, unhealthy, missing bounds and inverted bounds.
- Health is checked at startup and every 600 s, so an Ankr endpoint that turns unhealthy stays eligible until the next probe. That follows the documented startup-probe rule; read failures still fail closed per request.

## R-2 Expired envelopes — fixed

- `verify_signed_envelope` now rejects `maxTime <= closeTime` with reason `validity_window_expired` before the 300-second check, so the accepted window is `1 <= maxTime - closeTime <= 300`.
- The error maps to `STELLAR_UNSUPPORTED_ENVELOPE` (400), a frozen v1 code. The reason string is internal and not part of the contract, so no contract revision is needed.
- Property 3 now generates `maxTime` within the window and asserts close times `maxTime + 1` and `maxTime` are rejected and `maxTime - 1` and `maxTime - 300` are accepted, with `maxTime - 301` still rejected.
- Integration test `submit_validity_window_boundaries_and_reconciliation_safety` checks the boundaries at the route and that a rejected submission later reconciles as `not_found`, never `failed` or `rejected`.
- The 400 happens before any relay, so the app can treat the entry as not relayed.

## Evidence still required from Antigravity (Checkpoint 8)

- `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test --locked` and `cargo audit` on `4f43eb2`.
- Confirmation that merchant, Centiiv and Bitcoin behavior is unchanged.
- The live gates B19, B22 live relay, B24, B7, B8 and B9 remain unchanged.
