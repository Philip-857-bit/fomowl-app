# Stellar core review — tasks 4.10–4.12

Reviewer: Kiro (independent validation). Date: 2026-12-26.
Reviewed: `owllet-core` `feat/stellar-core` commit `132335e` (intents, builder, signature payload, hash, envelope codec).
Result: no blocking findings; tasks 4.10, 4.11 and 4.12 marked complete. Signing (tasks 4.13 onward) is not yet reviewed.

## Verification

| Check | Result |
| --- | --- |
| `cargo fmt --all -- --check` | Pass |
| `cargo clippy` with `-D warnings`, Stellar-only and all-features | Pass |
| `cargo test --no-default-features --features stellar --all-targets` | Pass, including the 5 new transaction tests and Property 1 |
| Task verify command `--all-features --test stellar_properties property_1` | Pass, 256 cases |
| `module_size_report.py --base 9918187` | Pass; `stellar.rs` 181, `stellar_envelope.rs` 37, `stellar_payload.rs` 27 lines |

Fixture provenance: the core test extracts `tests/fixtures/stellar/testnet.txt` and `memo-payments.txt` were compared against Kiro's JSON fixtures.
All 6 canonical cases match exactly (Signature_Payload hex, Transaction_Hash and full signed envelope bytes), and all 14 valid memo payment envelopes match byte for byte.
The core rebuilds each canonical transaction from its intent and reproduces the payload, hash and envelope.

## Against the specification

- Property 1 (R1.1, R15.16, R15.17): the payload equals `SHA-256(passphrase) || ENVELOPE_TYPE_TX || XDR(tx)`, the hash is SHA-256 of that payload, and pubnet and testnet hashes differ for every generated intent. R1.2 holds by the `StellarNetwork` type and the passphrase vectors.
- R15.1–R15.3: one operation, no operation source, source is an Ed25519 G-account only (R13.10).
- R15.5, R15.6, R15.9: sequence must equal the refreshed sequence plus one; per-operation fee must not exceed the confirmed maximum; `maxTime` must be 1 to 300 s after the observed ledger close.
- R15.10: only `ENVELOPE_TYPE_TX` is encoded; decoding rejects V0, fee bump, truncation, trailing bytes and inputs over 6,144 bytes, with an explicit depth limit of 32.
- R8.7: ChangeTrust limit must be `i64::MAX` (add) or 0 (remove); native trustlines rejected.
- R13.2, R13.5, R13.6: muxed destinations only for Payment, carrying the original id; muxed plus any memo is rejected; CreateAccount takes a G-account only.
- R24.5: payments to the asset issuer (including through an M-address) and trustlines to the source's own asset are rejected.
- R11.17–R11.18 (builder portion): the memo XDR from the validated `StellarMemo` is copied unchanged into the transaction and survives envelope encode and decode for all 14 vectors. A memo that cannot be represented never becomes a `StellarMemo`, so the builder cannot produce a different one. The signing-path portion stays open until task 4.13 onward.

## Notes (non-blocking)

1. `memo_survives_transaction_build_and_envelope_codec_exactly` compares only the memo field, because the test intent's amount (123456789) differs from the fixture payments (10000000). Using amount 10000000 would let the test assert the full payload and hash of all 14 memo envelopes.
2. The network minimum fee (R14.8, R14.9) and the CreateAccount minimum starting balance are not checked in the core; they belong to the app fee and reserve policies (tasks 10.1, 10.7). Re-check there.
3. Self-payments and CreateAccount to the source are rejected. This is stricter than the protocol and not required by the spec; keep it only if intended.