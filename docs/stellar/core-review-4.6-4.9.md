# Stellar core review — tasks 4.6–4.9

Reviewer: Kiro (independent validation). Date: 2026-12-26.
Reviewed: `owllet-core` `feat/stellar-core` commits `08d8e3f` (review corrections) and `aaee3f4` (amount and memo rules).
Result: no blocking findings; tasks 4.6, 4.7, 4.8 and 4.9 marked complete.

## Verification

| Check | Result |
| --- | --- |
| `cargo fmt --all -- --check` | Pass |
| `cargo clippy --no-default-features --features stellar --all-targets -D warnings` | Pass |
| `cargo clippy --all-targets --all-features -D warnings` | Pass |
| `cargo test --no-default-features --features stellar --all-targets` | Pass (memo vectors, amount boundaries, properties 6, 7, 12, 18, 19, SEP-0005 vectors) |
| Task verify commands `--all-features --test stellar_properties property_12`, `property_18`, `property_19` | Pass, 256 cases each |
| `module_size_report.py --base 9918187` | Pass; `stellar_amount.rs` 47 lines, `stellar_memo.rs` 71 lines |

Independent fixture comparison (`test/fixtures/stellar/acceptance/memo/encoding.json`, `@stellar/stellar-sdk` 17.5.0):
all 14 valid memo vectors match the core's XDR encodings byte for byte, and all 15 invalid vectors are rejected by the core tests.

## Against the specification

- R7.4–R7.6: amounts are exact integer stroops; more than 7 decimals, zero, signs, exponents, whitespace and values above `i64::MAX` are rejected without rounding.
- R11.4–R11.5: text memos are measured in UTF-8 bytes without normalization (NFC and NFD vectors encode differently); 29 bytes is rejected without truncation.
- R11.6: values are never trimmed (`  deposit 7  ` round-trips).
- R11.7–R11.10: `id` parses decimal digits only up to 2^64−1; `id 0` is distinct from `none`; `text "00042"` is distinct from `id 42`.
- R11.11–R11.13: hash and return accept 64 hex characters in any case and display lowercase; `id` displays without leading zeros.
- Review corrections from 4.1–4.5 are resolved: fixture source recorded in `stellar_vectors.rs`; `bs58` moved to dev-dependencies for Solana; CI module-size base falls back to the merge base.

## Notes (non-blocking)

1. `display_stellar_memo` uses `expect` for text memos. It cannot fail because `StellarMemo` is only built from `&str`, but keep the field private so that stays true.
2. R11.17 and R11.18 (encode exactly or fail signing) are only fully exercised once the transaction builder (task 4.10) uses these types; re-check there.
3. R13.11 (decimal muxed id display) is a property of the app display layer; nothing in these modules contradicts it.