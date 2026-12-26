# Stellar fixture generator provenance

Owner: Kiro (spec and validation lead). Spec: `stellar-native-integration`, tasks 1.3 to 1.6 (R26.3, R26.13).

## Independent implementation

| Item | Value |
| --- | --- |
| Second Stellar implementation (R26.3) | `@stellar/stellar-sdk` **17.5.0** (JavaScript, `@stellar/js-xdr` 5.0.0, `@noble/ed25519` 3.3.0, `@noble/hashes` 2.5.1) |
| BIP-39 and SLIP-0010 derivation | `lib/hd.mjs`, written against the BIP-39 and SLIP-0010 specifications using `node:crypto` only |
| Schema validation | `ajv` 8.20.0 (JSON Schema 2020-12), `ajv-formats` 3.0.1, `yaml` 2.9.1 |
| Runtime used to generate | Node.js 24.16.0, npm 11.4.1 |
| `package-lock.json` SHA-256 | `3d055847a11d979fed2fe88e646c3dab86bae8afda38a37a97630503a4084d31` |
| Generated | 2026-12-26 |

`@stellar/stellar-base` was not used: npm marks every 15.x release deprecated because it was merged into `@stellar/stellar-sdk`. The SDK's network client modules are installed but never called; the generator makes no network requests.

Neither the generator nor the validator imports Owllet production code (`owllet-core`, `fomowl_wallet/lib`, `backend/src`). The only code shared with the backend is the published contract (`backend/docs/contracts/stellar/v1/openapi.yaml`), which the validator reads as data.

## Inputs

- Mnemonics: SEP-0005 Test 1 and Test 2 only (published in stellar-protocol `ecosystem/sep-0005.md`). Generation fails unless both the independent derivation and the SDK reproduce every published public key, seed and `m/44'/148'` key.
- Network: `Test SDF Network ; September 2015` for every signed envelope. One negative case signs under the pubnet passphrase to prove network binding; nothing is broadcast.
- SEP-0005 keys are public, so anyone can fund them on testnet (Antigravity found Test 1 account 0 funded on 2026-12-26). The fixtures are offline and never depend on live account state; planned live testnet validation must create its own accounts and must not use these keys or the all-zero key as `not_found` examples.
- Secret keys are derived in memory and never written. Fixture files contain public keys, hashes, payloads, signatures and envelopes only.
- Circle USDC issuers (`lib/constants.mjs`) were read from Circle's published table on 2026-12-26. Independent sign-off is pending (B7).

## Generation-time self-checks

- `transactionHash == SHA-256(signaturePayload)` and the SDK hash agree for every envelope.
- Each canonical signature verifies over the hash, does not verify over the raw payload, carries the source key hint and survives an SDK parse round trip.
- `lib/reference-verifier.mjs` (the gateway check order from design "Envelope verification") accepts every canonical envelope and returns the declared error code for every negative-network case.
- Discovery outcomes come from a reference model of R18.6 to R18.8, R18.12, R18.26 to R18.27 and R18.35 in `lib/sections/discovery.mjs`. Pending, saved and excluded indexes reset the consecutive unused run (Codex acceptance, 2026-12-26); generation fails if resolving a pending index would require extending a scan.
- Sequence lookup outcomes in `horizon-only/` come from the reference model in `lib/sequence-scan.mjs` (failed transactions included, requested-source records only, `scanStop`, nullable `scannedMinSequence`). Provider candidate lists in `providers/` come from the reference model in `lib/sections/providers.mjs`.
- Horizon-only exchanges use the field names Antigravity recorded from public SDF and Ankr Horizon (`backend/docs/integrations/stellar-providers.md`) and the exact-ledger observation rule.

## Commands

```text
npm ci --prefix tools/stellar_fixtures
node tools/stellar_fixtures/generate.mjs           # write fixtures
node tools/stellar_fixtures/generate.mjs --check   # exit 1 on any byte difference
node tools/stellar_fixtures/validate-contract.mjs  # contract conformance (add --verbose to list negative findings)
```

Run from `fomowl_wallet/`. Output paths are resolved against the parent workspace that contains both `fomowl_wallet/` and `backend/`; `generate.mjs` writes the backend copies under `backend/tests/fixtures/stellar/acceptance/`. CI in either repository needs the sibling checkout to run the generator; each repository can still read its own committed copies.

## Updating

Changing the SDK version, a constant or a generator section changes fixture bytes. Regenerate, record the new version and lockfile hash here, and treat the change as a Shared_Contract revision when it touches `contract/`, `envelopes/` or `negative-network/` (R25.6).
