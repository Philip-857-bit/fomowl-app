# Stellar Flutter review — tasks 10.9–10.13 (commit 06cf0eb)

Reviewer: Kiro (independent validation). Date: 2026-12-28.
Reviewed: `fomowl_wallet` `feat/stellar-native` commit `06cf0eb` (memo source merge, SEP-29 gate, send gate, Properties 20, 21 and 16).
Result: no blocking findings; tasks 10.9, 10.10, 10.11, 10.12 and 10.13 marked complete.

## Verification

| Check | Result |
| --- | --- |
| `flutter test --concurrency=1 test/stellar/transfers test/stellar/assets test/stellar/account` | Pass, 77 tests (transfers 29: memo merge 7, SEP-29 10, send gate 8, operation selector 4) |
| `flutter analyze` on the 6 Dart files in the commit | No issues |
| `dart run tools/module_size_report.dart --base 1391e9d` | Pass, 33 new modules; `stellar_memo_policy.dart` 81, `stellar_send_gate.dart` 168 lines |

Independent fixtures:
- all 15 cases of `memo/preflight.json`: 6 input-merge rows in the merge test and 9 step rows in the SEP-29 test;
- the 5 trustline add/remove decision rows of `reserves/balances.json` in the send-gate test.

## Memo merging (10.9, 10.10, Property 20)

- Inputs arrive already parsed by the core (R11.14). Two inputs that differ in type or value stop with `conflict` (R11.15). The QR versus manual text rows and the type conflict `text "42"` versus `id 42` both stop.
- An explicit choice resolves a conflict only if it names one of the supplied inputs with the same origin, type and value. A choice that matches no input stays a conflict.
- The selected input is returned unchanged; the property test uses `same(other)`. Whitespace and leading zeros are preserved.
- 256 generated combinations of type, value, whitespace and origin pass.

## Muxed-address restrictions (R13.6, R12.5)

- An M-address with any memo other than `none` is rejected as `muxedWithMemo`, whatever the source: QR, payment request, provider instruction and manual all pass in the fixture rows. This check runs before an explicit choice is applied, so a choice cannot override it.
- For an M-address, the SEP-29 check is skipped, because the muxed ID routes the payment (fixture `sep0029_skipped_for_muxed`).

## SEP-29 enforcement (10.11, Property 21)

- Unavailable flag or no observation gives `unavailable`. An observation older than 30 s gives `stale`. Both block regardless of memo (R12.4).
- `required` with `none` gives `required`; `required` with empty text gives `emptyText` (R12.2, R12.3). `required` with `id 0` is allowed.
- `not_set` with `none` needs an acknowledgement (R12.6). The acknowledgement is invalidated when the flag changes.
- A flag that changed between confirmation and the pre-sign refresh sets `reconfirm` (R12.8). Fixture `memo_required_flag_changes_before_signing` blocks with `required` and `reconfirm: true`.
- All 9 step fixtures and 256 generated flag, freshness, address, acknowledgement and memo combinations pass.

## Send gate (10.12, 10.13, Property 16)

- **Multi-signature restriction** (R15.14): signing is allowed only when the master key is the single signer, its weight equals the master weight (1 to 255), and the low, medium and high thresholds are no higher than that weight. An extra signer or `high` above the master weight gives `unsupportedSigners`.
- **Maximum-fee inclusion** (R14.7, R9.11, R10.9):
  - XLM sends and CreateAccount need maximum fee plus amount to be no more than spendable XLM.
  - Issued-asset sends need the maximum fee to be no more than spendable XLM.
  - ChangeTrust uses the trustline policy, which adds one base reserve when adding.
  - Shortfalls are exact to one stroop. The fee must be at least the network minimum and fit `uint32`.
- **Destination trustlines** (R10.4 to R10.8):
  - destination evidence must be fresh (via `selectOperation`);
  - the destination needs exactly one trustline for the asset, `authorized`, with Receive_Capacity at least the amount;
  - the source needs an authorized trustline and enough Spendable_Asset (balance minus selling liabilities).
  - Absent, unauthorized, full, stale, issuer and self destinations each give their own typed reason.
- **Activation** (R9.4): CreateAccount below 2 × Base_Reserve returns the minimum. An intent whose operation differs from the selected one gives `wrongOperation`. USDC to an unfunded account gives `needsActivation`.
- **Trustline changes** (R8.8, R8.12, R8.13): the limit must be 0 or `i64::MAX`. Removal needs zero balance and zero liabilities.
- The 256-case property varies these nine conditions: issued versus native, a 1-stroop XLM shortfall, source freshness, an extra signer, threshold, source authorization, source selling liabilities, destination buying liabilities and asset. The expected outcome matches each case.

## Reserve fixture decisions

These rows now run through the send gate with the fixture's fee and reserve, and each matches its `allow` or `block` decision and reason:
- `trustline_add_requires_reserve`: allow;
- `trustline_add_insufficient_reserve`: block with `insufficientXlm`;
- `trustline_remove_releases_reserve`: allow;
- `trustline_remove_blocked_by_balance` and `trustline_remove_blocked_by_liabilities`: block with the matching reason.

This resolves note 2 of `flutter-review-10.4-10.8.md` for the trustline rows.

## Notes (non-blocking)

1. Three reserve decision fields are not wired to the gate yet: `belowMinimumDecision` (`xlm_only_activation`), `sendXlmDecision` (`zero_spendable_xlm`) and `sendOfFortyDecision` (`issued_receive_capacity`). Synthetic tests cover the same boundaries; wiring the rows would tie them to the independent data.
2. `checkSend` ignores `intent.memo`, and `paymentMemo` reports `reconfirm` as a flag beside a possibly null block. The intent flow must run both gates before confirmation and again on refreshed evidence before signing, and must require new confirmation when `reconfirm` is true even if nothing is blocked (R12.8). Add a test for that in the intent or review flow.
3. `paymentMemo` applies only to Payments. CreateAccount and ChangeTrust have no existing destination account to flag, so R12.7 is satisfied.

## Frozen contract

Unchanged. The `openapi.yaml` blob is still `08e8df14b3a416e22ca379c1b192e7a1ef0a9ef0`.
