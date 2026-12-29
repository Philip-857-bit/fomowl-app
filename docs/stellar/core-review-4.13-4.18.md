# Stellar core review — tasks 4.13–4.18

Reviewer: Kiro (independent validation). Date: 2026-12-26.
Reviewed: `owllet-core` `feat/stellar-core` commit `c9ecd87` (typed signer, envelope verification, signing session, Properties 2, 22 and 23).
Result: no blocking findings; tasks 4.13 to 4.18 marked complete. The vault (task 4.19 onward) is not yet reviewed.

## Verification

| Check | Result |
| --- | --- |
| `cargo fmt --all -- --check` | Pass |
| `cargo clippy -D warnings`, features `stellar,signing-session` and all features | Pass |
| `cargo test`, features `stellar,signing-session` | Pass, 27 tests (4 + 1 + 1 + 12 + 5 + 4) |
| `cargo test`, feature `stellar` only | Pass |
| `cargo test --locked --all-features -j 2` (full suite) | Pass, 129 passed, 0 failed, 0 ignored |
| Task commands `--all-features --test stellar_properties property_2`, `property_22`, `property_23` | Pass (3, 1 and 1 tests) |
| `module_size_report.py --base 9918187` | Pass; `signing/stellar.rs` 41, `stellar_session.rs` 114, `transactions/stellar_verify.rs` 125, `transactions/stellar.rs` 207 lines |

Fixture provenance: `assert_session_matches_sdk` provisions SEP-0005 test vector 1, index 0, into a signing session, signs each fixture intent and compares the whole signed envelope with the SDK fixture bytes.
The test extracts match Kiro's `@stellar/stellar-sdk` 17.5.0 fixtures: all 6 canonical signed envelopes (`envelopes/canonical-testnet.json`) and all 14 valid memo payment envelopes (`memo/encoding.json`) match byte for byte.
Earlier note 1 from the 4.10–4.12 review is resolved: the memo test now uses amount 10000000 and compares the full transaction.

## Against the specification

- Property 2 (task 4.14): `Ed25519HashSigner::sign_hash` signs only the 32-byte Transaction_Hash, never the payload or XDR, and the hint is the last 4 bytes of the public key. The property checks the signature verifies against the hash and fails against the payload.
- Property 22 (task 4.16): build, sign, encode and decode returns the same transaction and one signature that verifies over the intent network's hash.
- Property 23 (task 4.17): over 256 generated envelopes, each mutation yields the matching typed `StellarMismatch`: sequence, fee, preconditions, memo, source, operation count, operation source, operation type, amount or starting balance or trust limit, destination, muxed id or asset, network (`NetworkOrSignature`) and a missing signature. A flipped hint byte (`Signature`) and corrupted signature bytes (`NetworkOrSignature`) are covered by the example test `signature_and_confirmation_failures_are_typed`.
- Envelope verification (task 4.15): exactly one signature, the hint must match the source key, and `verify_strict` runs over the hash computed for the intent's network, so a testnet envelope cannot pass as pubnet. Mismatches are typed with the field that differed.
- Signing session (task 4.18): `StellarAccountHandle` holds a `Weak` reference and is checked with `ptr_eq`, so a handle from another session or from a removed or locked account is rejected with `StellarSigningError::Session`. `sign_transaction` checks the source, rebuilds the checked transaction, signs the hash, encodes, decodes and verifies before returning bytes.
- R11.17–R11.18 (signing portion): the memo signed equals the validated memo for all 14 vectors. This closes the item left open in the 4.10–4.12 review.

## Notes (non-blocking)

1. `remove_account` and `lock` drop the session's `Arc`; a `Weak` handle cannot keep the key alive, and `SigningKey` zeroizes on drop. The only other strong reference is the temporary upgrade inside `sign_transaction`, which ends with the call. Re-check this when the vault (task 4.19) adds storage and recovery paths.
2. `StellarSigner` is a trait with `SignerKey::Ed25519` only, so a hardware or remote signer can be added later without changing the session API.
3. No test adds a second signature. The verifier requires exactly one, but a case appending a valid duplicate signature would pin that rule.
4. `handles_are_revoked_and_cannot_cross_sessions` asserts `is_err()` only. Asserting `StellarSigningError::Session` (and `Mismatch` for the sequence and time cases) would keep the error types from drifting.
5. The full suite takes about 20 s for the signing property tests on this machine; keep `-j 2` in local runs because the compiler has failed with out-of-memory errors at higher parallelism.
