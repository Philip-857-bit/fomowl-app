# Stellar Flutter review — tasks 10.4–10.8 (commit 255cbce)

Reviewer: Kiro (independent validation). Date: 2026-12-28.
Reviewed: `fomowl_wallet` `feat/stellar-native` commit `255cbce` (asset verification, trustline policy, receive predicate, operation selection, fee policy).
Result: no blocking findings; tasks 10.4, 10.5, 10.6, 10.7 and 10.8 marked complete.

## Verification

| Check | Result |
| --- | --- |
| `flutter test --concurrency=1 test/stellar/assets test/stellar/transfers test/stellar/account` | Pass, 52 tests (assets 17, transfers 4, account 31) |
| `flutter analyze` on the 8 Dart files in the commit | No issues |
| `dart run tools/module_size_report.dart --base 1391e9d` | Pass, 31 new modules, none over 300 lines (largest new file `stellar_trustline_policy.dart` 111) |

Independent fixtures used:
- `assets/identity.json`: both `pinnedIssuers`, all 7 `identity` rows, all 6 `trustlines` rows and both `issuerDestinations` rows.
- `reserves/balances.json`: through the 10.1 tests.

## Issuer identity and counterfeit USDC (10.4, 10.5)

- Compiled pins:
  - pubnet `GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN`;
  - testnet `GBBD47IF6LWK7P7MDEVSCWR7DPUWV3NY3DTQEVFL4NAT4AQH3ZLLFLA5`.
  - Both equal the fixture's `pinnedIssuers` and Circle's published USDC issuers. Independent sign-off (live gate B7) is still required before mainnet.
- An asset is verified only when it is native XLM, or equals the pin for the active network and the gateway list contains that exact identity. This matches the glossary's Verified_Asset and Property 13.
- Identity is code plus issuer, and code comparison is case-sensitive (R8.1, R8.2, R8.4). The fixtures reject counterfeit USDC with the right code, the pubnet issuer used on testnet, and lowercase `usdc`.
- A gateway USDC entry with another issuer is never verified and reports `pinned_issuer_mismatch` (R8.5).
- Trustline creation and issued-asset sends require verification, so QR and deep-link assets cannot bypass it (R8.15, R10.2).

## Trustline policy and receive capacity (10.4, 10.6)

- Add: spendable XLM must cover the maximum fee plus one base reserve; otherwise `insufficientXlm` with the exact shortfall (R8.8). This is one stroop exact in the test: 15,000,099 stroops gives a 1-stroop shortfall. The limit is `i64::MAX`, which matches the fixture `own_trustline_created_at_max_limit`.
- Remove: requires zero balance and zero buying and selling liabilities, and costs only the fee. The limit is 0 (R8.12).
- Stale reserve, stale ledger, a missing fee or a fee below the network minimum returns `unavailable` instead of allowing the change.
- Own receipt (Property 14):
  - XLM is receivable whenever the account is active, regardless of spendable XLM (R6.9).
  - USDC needs an `authorized` trustline with Receive_Capacity at least 1 stroop, or at least the incoming amount (R6.4, R6.5, R8.13). `unauthorized` and maintain-liabilities-only cannot receive (R8.9, R8.10).
  - An absent account receives nothing.
- Destination line checks map the fixture's unauthorized, maintain-liabilities-only, full, absent and unavailable rows to the expected blocks.

## Operation selection and activation minimums (10.7, 10.8)

- Self-payments and payments to the asset issuer are blocked first (R9.10, R10.10). The issuer check uses the base account, so the M-address issuer row is also blocked (R13.4).
- The destination evidence must be for the same network and base account and at most 30 s old; otherwise `refreshDestination` (R9.3).
- Found destination: Payment. Absent destination:
  - XLM to a G-address gives CreateAccount only with a fresh reserve and an amount of at least 2 × Base_Reserve, otherwise `refreshReserve` or `belowMinimum` with the minimum (R9.1, R9.4, R9.5);
  - an issued asset gives `needsActivation` (R10.3);
  - an M-address gives `muxedNeedsAccount` (R13.5).
- Property 15 covers all 256 combinations of evidence, freshness, muxing, asset, amount at the minimum or one below, reserve availability, self-send and unavailability.

## Fee policy (10.7)

- The per-operation fee is `max(fresh network minimum, recommended)`. The minimum comes from a `/ledger` or `/fees` observation at most 60 s old, with no fixed floor (R14.8).
- Without a fresh minimum, the quote is `null`, which blocks signing (R14.9). The same ledger sequence with two different base fees is treated as incoherent and returns `null`.
- Stale fee statistics can only raise the fee above the fresh minimum. Missing or stale statistics set `warnDelay` (R14.6).
- Maximum fee is per-operation fee × operation count (R14.3), rejected above the XDR `uint32` range.
- `confirmHighFee` is true strictly above 10,000 stroops per operation, matching the design's cap (R14.5).

## Notes (non-blocking)

1. **Fixture wording (resolved).** The `gateway_list_disagrees_with_pinned_issuer` row now states that pinned USDC is unverified when the gateway does not approve it, matching the test and the glossary. See `flutter-review-9.13-10.3.md`.

2. **Decision fields not asserted.**
   - The reserve fixture rows' decision fields are not asserted against `StellarTrustlinePolicy`: `addTrustlineDecision`, `removeTrustlineDecision` and `sendOfFortyDecision`.
   - Synthetic tests cover the same boundaries, so this is not a gap in behavior. Wiring the rows directly would tie the policy to the independent data.
3. **Maximum fee in send-path spendable checks.** R14.7 requires the maximum fee in every spendable-XLM check. The trustline policy does this. The send path (intent creation, a later task) must also subtract the maximum fee, and the XLM amount when sending XLM, from spendable XLM.
4. **Remaining checks are deferred.** `selectOperation` deliberately leaves memo, destination trustline and source balance checks to later steps. The intent builder must apply `destinationLineBlock` for issued-asset Payments (R10.5) before it creates an intent.

## Frozen contract

Unchanged. The `openapi.yaml` blob is still `08e8df14b3a416e22ca379c1b192e7a1ef0a9ef0`.
