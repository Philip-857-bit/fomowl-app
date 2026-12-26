# Stellar_Core independent signing review checklist

**Spec:** `stellar-native-integration`, task 1.7 (R26.15). **Author:** Kiro. **Date:** 2026-12-26.  
**Scope:** the Stellar_Core code in `owllet-core` (`accounts/stellar*.rs`, `transactions/stellar*.rs`, `signing/stellar.rs`, `stellar_session.rs`, `stellar_vault.rs`) and its FRB wrappers in `fomowl_wallet/rust/src/api/stellar_*.rs`.  
**Reviewer:** must not have written the reviewed code (blocker B9: no reviewer is assigned yet).

Testnet enablement requires every item below to be checked, with the reviewed `owllet-core` commit recorded at the end (R26.15). For each item, the reviewer records the file and line reviewed and the test or fixture that proves it. "Fixture" paths are relative to `fomowl_wallet/test/fixtures/stellar/acceptance/`, generated independently with `@stellar/stellar-sdk` 17.5.0 (`tools/stellar_fixtures/PROVENANCE.md`).

## 1. Hash versus payload signing (KD3)

- [ ] The Signature_Payload is built as `Network_ID ‖ ENVELOPE_TYPE_TX ‖ XDR(Transaction)`; `Network_ID = SHA-256(passphrase)` (Property 1). Evidence: `envelopes/canonical-testnet.json` `signaturePayloadHex` and `networkIdHex` match byte-for-byte.
- [ ] `Transaction_Hash = SHA-256(Signature_Payload)`, computed once in `stellar_payload.rs` and reused by signing and by the value returned to the app.
- [ ] Ed25519 signs the 32-byte hash, never the payload bytes and never the envelope bytes (Property 2). Evidence: `negative-network/rejections.json` cases `signature_over_raw_payload` and `hash_from_envelope_bytes` are rejected by the core verifier.
- [ ] The signing call takes the hash type (a 32-byte newtype), so a payload or envelope buffer cannot be passed by mistake.
- [ ] Signing uses deterministic Ed25519 (RFC 8032); the canonical fixture signatures reproduce exactly.

## 2. Decorated signature hint

- [ ] The hint is the last 4 bytes of the 32-byte public key of the signing key (Property 2). Evidence: `envelopes/` `signer.hintHex`.
- [ ] Exactly one Decorated_Signature is attached for the MVP master-key signer; the code refuses to attach a signature whose hint does not match the signer key.
- [ ] `negative-network/` `wrong_decorated_hint` is rejected.

## 3. Network binding

- [ ] `StellarNetwork` accepts only `stellar:pubnet` and `stellar:testnet` with their exact passphrases; any other passphrase or key is rejected (Property 1, R1.1, R1.2).
- [ ] The network used to hash is taken from the Transaction_Intent and the active Stellar_Network, never from a default.
- [ ] The same intent hashes differently on pubnet and testnet (Property 1); `negative-network/` `wrong_network_signature` fails verification on testnet.

## 4. Envelope shape (KD5, R15.2, R15.3, R15.11)

- [ ] The builder emits only `ENVELOPE_TYPE_TX` (never `TX_V0` or fee bump) with an Ed25519 (G) source; M-address sources are refused (R13.10).
- [ ] Exactly one operation, of type CreateAccount, Payment or ChangeTrust, with no operation source.
- [ ] Preconditions are `PRECOND_TIME` with finite `maxTime`; no ledger bounds, min sequence, min sequence age or gap, or extra signers.
- [ ] `maxTime` is at most 300 s after the gateway-observed ledger close time, default 120 s (R15.9).
- [ ] Fee per operation is at least the fresh network minimum `baseFeeStroops`; no hard-coded floor (R14.8, R14.9).
- [ ] Every fixture in `negative-network/` with `expected.coreVerifier` starting `reject:` is rejected with the named reason. Evidence: `owllet-core/tests/stellar_negative.rs`.

## 5. Verifier completeness (Properties 22, 23)

- [ ] Signing runs only after the decoded envelope is compared with the confirmed intent field by field: source, sequence, fee, time bounds, memo type and bytes, operation type, destination (G or M with Muxed_ID), asset code and issuer, amount, starting balance and trustline limit.
- [ ] A single-field mutation of any of these fails and names the field (Property 23). Evidence: `negative-network/` `altered_trustline_limit` (gateway cannot see it; only the core catches it).
- [ ] Every u64 and amount crosses FFI as a decimal string and round-trips exactly (Property 12, KD12). Evidence: `memo/encoding.json` id vectors, `envelopes/` intents.
- [ ] Memo bytes are encoded exactly as entered, without trimming or normalization (Properties 18, 19). Evidence: `memo/encoding.json` cases `text_untrimmed_whitespace`, `text_nfc`, `text_nfd`, `text_28_bytes`, `text_29_bytes`, `id_u64_max_plus_one`.
- [ ] M-address destinations encode as `MuxedAccount` with the original ID; an M-address with any memo other than `none` is refused (R13.2, R13.6).
- [ ] StrKey decoding checks version byte, length and CRC16-XModem, and rejects every single-character substitution (Property 7).

## 6. Derivation (Property 6)

- [ ] Path is exactly `m/44'/148'/index'` with SLIP-0010 Ed25519, hardened components only; index is rejected when negative or ≥ 2^31 (R2.4, R2.5). Evidence: `derivation/sep0005.json`, `derivation/index-bounds.json`.
- [ ] Moving SLIP-10 behind the `ed25519` feature leaves Solana vectors byte-identical (B17).
- [ ] The MetaMask cross-check in `derivation/metamask-cross-check.json` is filled with a live capture (currently `evidence.status: pending`).

## 7. Vault binding (Property 8, R3)

- [ ] The sealed record uses AES-256-GCM with AAD `owllet-wallet:v1:AES-256-GCM:stellar:{G-address}` (design "Data models"); the plaintext is the 32-byte Ed25519 seed. Open fails for another address, another wrapping key or any single-byte change of nonce, ciphertext or AAD.
- [ ] Opening the vault for signing re-derives the G-address and compares it with the bound address before any signature.
- [ ] The vault format is versioned and a future signer type can be added without resealing existing records (signer migration compatibility).

## 8. Zeroization and secret handling

- [ ] Seeds, SLIP-10 intermediate keys and the Ed25519 secret live in `Zeroizing` buffers or `zeroize`-on-drop types, including on every error path.
- [ ] Session handles are opaque; no API returns secret bytes except the explicit, user-confirmed export (R3).
- [ ] No secret, S-StrKey or signed envelope appears in logs, panics, `Debug` output or FRB error messages.
- [ ] The signing session closes and wipes key material after each sign call and when the vault locks.

## 9. Dependencies

- [ ] The core pins `stellar-xdr = "=30.0.0"` with `default-features = false, features = ["std"]` as chosen in `owllet-core` `docs/stellar-dependency-review.md` (Option A, commit `b0406c1`), and decodes with explicit size and depth limits, never `Limits::none()`.
- [ ] RUSTSEC-2026-0620 (`curve25519-dalek` 4.1.3, AVX-512 scalar multiplication) is assessed for every target that signs or verifies: mobile ARM builds, x86 simulators and the backend hosts that run `envelope_verify`. Record whether AVX-512 code paths are compiled in and reachable, and the upstream fix status.

## 10. Signer abstraction

- [ ] `StellarSigner` is the only path to a signature; the Ed25519 hash signer implements it without exposing the key.
- [ ] The trait accepts the Transaction_Hash type and returns a Decorated_Signature, so a later hardware or migrated signer plugs in without changes to the builder or verifier. No post-quantum, smart-account or sponsorship path is present (out of scope).

## Record

| Field | Value |
| --- | --- |
| Reviewer | |
| `owllet-core` commit reviewed | |
| `fomowl_wallet` commit reviewed (FRB wrappers) | |
| Fixture generator version and lockfile hash | `@stellar/stellar-sdk` 17.5.0, see `tools/stellar_fixtures/PROVENANCE.md` |
| Findings and their resolution | |
| Date | |
