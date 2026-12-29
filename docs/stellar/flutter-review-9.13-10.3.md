# Stellar Flutter review — tasks 9.13–9.15 and 10.1–10.3 (commits 3ce4fec, 20a1873)

Reviewer: Kiro (independent validation). Date: 2026-12-28.
Reviewed: `fomowl_wallet` `feat/stellar-native` commits `3ce4fec` (gateway transport, codecs, endpoint clients, Properties 33 and 5) and `20a1873` (activation, reserves, Properties 10 and 11). The review also rechecks the uncommitted discovery collision fix.
Result: no blocking findings; tasks 9.13, 9.14, 9.15, 10.1, 10.2 and 10.3 marked complete. Tasks 9.11 and 9.12 stay open until the discovery work is committed.

## Verification

| Check | Result |
| --- | --- |
| `flutter test --concurrency=1` on `test/stellar`, `test/discovery`, `bitcoin_seed_discovery_test`, `discover_network_access_test`, `storage_service_test`, `seed_account_activity_service_test` | Pass, 101 tests (run on `20a1873` plus the uncommitted discovery files) |
| In-scope counts | `network/contract_test` 1 (all 152 cases), `network/no_secret_property_test` 7, `account/network_scope_property_test` 1, `account/activation_property_test` 2, `account/reserves_property_test` 14 (incl. 12 fixture rows), `discovery/cross_chain_regression_test` 15, `discovery/save_guard_property_test` 3 |
| `flutter analyze` on every Dart file changed since `aff2e6b`, plus modified and untracked files | No issues |
| `dart run tools/module_size_report.dart --base 1391e9d` | Pass, 31 new modules, none over 300 lines (`stellar_http_transport.dart` 237; `contract.g.dart` is generated) |
| `dart run tools/stellar_import_boundary_check.dart` | Pass |
| `tools/stellar_contract.py` regenerated in a scratch worktree from `backend-stellar/docs/contracts/stellar/v1/openapi.yaml` | Byte-identical `contract.g.dart`. The script refuses any `openapi.yaml` whose SHA-256 is not `570b6db0…` (draft.3) |

## Contract conformance (9.13)

- The schema table is generated from the frozen contract and interpreted by `schema.dart`. That covers `$ref`, `const`, `enum`, `allOf`/`anyOf`/`oneOf`, `if`/`then`/`else`, types, required fields, `additionalProperties`, item and string bounds, patterns, UTC `date-time`, `uuid` and canonical base64.
- The contract test loads every case in Kiro's `contract/*.json`. It asserts 152 cases over 12 operations, and that each request and response conforms or fails exactly as the fixture states. Rows with an unknown network expect 404.
- Semantic checks beyond the schema:
  - the response network equals the requested network;
  - coverage is within the observed ledger;
  - fee tiers are non-decreasing;
  - `found` accounts match the requested ID;
  - destination base account and muxed ID equal the locally parsed destination;
  - activity results cover exactly the requested IDs;
  - the submit hash equals the natively verified hash;
  - transaction ledger and close time are not after the observation;
  - sequence-lookup `scanStop` agrees with `scannedMinSequence`;
  - `Retry-After` agrees with the body hint, and 429 needs a positive value.

## Gateway authentication and secret isolation (9.13, 9.14)

- Every POST carries `Authorization: Bearer` from the existing `WalletBackendAuthService.ensureWalletSession` and the lowercase EVM wallet identity. Public GETs (capabilities, ledger, fees, assets) send no credentials. This matches the contract's `WalletSessionBearer` security on the eight POST routes.
- A 401 invalidates the session.
- Requests are validated against the frozen schema before authentication. Unknown fields are rejected by `additionalProperties`. Bodies over 16,384 bytes, S-StrKey-shaped values and non-numeric cursors are rejected.
- Property 33: 256 generated requests carrying an S-secret under `seed`, `mnemonic`, `recoveryPhrase`, `wrappingKey`, `secretKey` and similar keys, or as a cursor, fail before authentication and before any HTTP send.
- Redirects are disabled. Responses are capped at 4 MiB, matching `freshness.md`. Requests time out after 15 s and are aborted on dispose. Results are frozen (unmodifiable) before return.

## Retry handling (9.13)

- `Retry-After` and 429 responses defer every later request in the wallet session. A 202 defers by `retryAfterSeconds`. A 0-second hint becomes 1 s.
- Client budgets:
  - submit 20 per minute and activity 10 per minute, matching `freshness.md`;
  - destination 1 per 3 s, the documented typing debounce;
  - an overall 60 per minute.
  - The overall bucket also counts submit and activity, so the client is stricter than the gateway's general bucket. That is conservative and acceptable.
- Identical reads share one in-flight request, and only one activity batch runs at a time.
- Submit is never coalesced. It requires the native verifier and re-checks the expected hash before dispatch. Any failure after dispatch, a 502/504, or an unparseable or off-contract response is marked `uncertain`, so it becomes Unknown_Outcome and is never treated as failure (R16).
- Legacy middleware bodies (governor, maintenance, feature disabled) are accepted by status through the generated error schemas and mapped to v1 codes.

## Network separation (9.13, 9.15)

- The URL path carries the network key. The response `networkKey` must match. Policy is re-checked before dispatch and again before a read result is returned, so results arriving after a disable or shutdown are discarded.
- Property 5 interleaves 256 admissions across pubnet and testnet and checks that each network keeps its own timestamp. Today the public store is the only persisted network-scoped state. Extend this property to the journal and caches when tasks 11.x add them (R1.3, R17.8).

## Activation and reserves (10.1–10.3)

- Activation (Property 10):
  - no completed lookup gives `addressAvailable`;
  - `found` gives `active` regardless of balance (R5.6);
  - `not_found` with an observed ledger above 0 gives `unactivated`;
  - everything else gives `activationUnknown`, never `unactivated` (R5.1–R5.5).
- The transport maps transport and format failures to `AccountUnavailable`. Other gateway errors, such as rate limiting, are rethrown, and the caller must also present them as `activationUnknown`.
- Minimum balance = (2 + subentries + numSponsoring − numSponsored) × Base_Reserve. Spendable XLM = balance − minimum − native selling liabilities, floored at zero (R7.1, R7.2, R7.11). Any value outside the signed 64-bit stroop range throws.
- Stale data gives `spendabilityUnknown`, never `reserveOnly` (R7.10). Stale means an account older than 30 s, a ledger older than 60 s, a future timestamp, a different network or negative units. Zero spendable gives `reserveOnly` (R7.7).
- The CreateAccount minimum is 2 × a fresh Base_Reserve for the same network, otherwise `null`. Receive_Capacity = limit − balance − buying liabilities.
- Property 11 checks 256 random combinations against an exact reference. All 12 rows of `reserves/balances.json` match the minimum, spendable, after-add and after-remove minimums and the receive-capacity values.

## Discovery collision fix (uncommitted, recheck)

- The save guard now returns `alreadyPresent` when the derived address already exists outside this seed group. Before, it returned `stop`.
- The scan treats `alreadyPresent` as used for gap counting, never saves or provisions it, advances the checkpoint and continues. This resolves finding 2 of `flutter-review-aff2e6b-9.11-9.12.md`.
- A guard test (`attempt(1, '0xa')` gives `alreadyPresent`) and a scan test (`a separately imported key cannot hide a later funded account`) cover it. Both pass.
- Tasks 9.11 and 9.12 stay open only because the work is uncommitted.

## Notes (non-blocking)

1. The account client returns `AccountUnavailable` only for `STELLAR_PROVIDER_UNAVAILABLE`. Callers must map every other gateway error to `activationUnknown` and `spendabilityUnknown` (R5.4, R19.23).
2. The S-StrKey regex scan of the encoded body is a backstop. The main control is the schema's closed field set. Keep both.
3. A 429 on one network defers both networks for that wallet session. This matches the gateway's per-wallet limit.

## Fixture correction (Kiro)

- In `assets/identity.json`, `gateway_list_disagrees_with_pinned_issuer` previously listed the pinned issuer under `verifiedUsdcIssuer` and `trustlineIssuerUsed`. Those names suggested pinned USDC stays verified when the gateway lists only a counterfeit.
- The approved glossary defines Verified_Asset as both a Pinned_Issuer and present on the gateway's approved list (R8.4, R8.5). The row now expects:
  - `gatewayUsdcEntry: unverified` and `diagnostic: pinned_issuer_mismatch`, as before;
  - `pinnedUsdcVerified: false` with `pinnedUsdcReason: pinned_issuer_not_approved_by_gateway`;
  - `onlyVerifiableUsdcIssuer`: the pinned issuer;
  - `addTrustlineDecision: block` and `sendDecision: block`.
- Change made in the generator source `tools/stellar_fixtures/lib/sections/assets.mjs`, then regenerated:
  - `generate.mjs --check` reports no drift across 26 files;
  - only the mobile-only `assets/identity.json` changed;
  - contract validation still passes 152 cases;
  - the asset and transfer tests still pass (21).
- This fixture is not part of the frozen contract package or the backend fixture freeze list. The `openapi.yaml` blob is still `08e8df14b3a416e22ca379c1b192e7a1ef0a9ef0`.
