# Stellar Flutter review — tasks 10.14–10.15 and 11.3–11.7 (commits bc99827, 3b6a7df)

Reviewer: Kiro (independent validation). Date: 2026-12-28.
Reviewed: `fomowl_wallet` `feat/stellar-native` commits `bc99827` (journal model, codec, store, state machine, evidence, source lock, duplicate policy) and `3b6a7df` (relay scheduler, reconciliation service).
Result: no blocking findings.
- Tasks 10.14, 10.15, 11.3, 11.4, 11.5, 11.6 and 11.7 are marked complete. Section 10 completed with 10.14.
- The R16.9 discrepancy is resolved in requirements Revision 10.
- The physical-device durability gate (task 11.13, design B12) stays open.

## Verification

| Check | Result |
| --- | --- |
| `flutter test --concurrency=1 test/stellar/submission test/stellar/account test/stellar/transfers` | Pass, 83 tests (submission 23: state machine 10, capacity 6, reconciliation 6, duplicate 1) |
| `flutter analyze` on the 16 Dart files in both commits | No issues |
| `dart run tools/module_size_report.dart --base 1391e9d` | Pass, 42 new modules, none over 300 lines (`reconciliation_service.dart` 276, `journal_state_machine.dart` 218) |

Independent fixtures:
- `submission/journal-scripts.json` has 21 scripts. The state-machine test replays the 7 that start with `attempt_recorded`, event by event, and checks attempt counts and final states:
  - `crash_after_relay_status_pending`, `crash_after_relay_status_not_found`;
  - `lost_response_counts_across_restart`, `in_flight_is_not_an_attempt`, `coordination_unavailable_is_not_an_attempt`;
  - `late_success_after_timeout`, `bad_auth_after_uncertain_relay_is_not_definitive`.
- The other 14 scripts are covered by equivalent synthetic tests. See note 1.

## Duplicate prevention (10.14, 10.15, R16.2, R16.30)

- `JournalStore.insert` refuses a second entry with the same Intent_ID or Transaction_Hash in the active journal or the archive.
- `SourceLock` returns `sameIntent` for a repeated confirmation, including after the entry was compacted. The double-tap test signs once.
- `duplicateIntentWarning` (Property 26) fires exactly when a same-network, same-source entry in `unresolved`, `needsReview` or `rejected` has the same destination, including the muxed ID, the same asset identity and the same amount. A different memo, fee, sequence or Intent_ID does not suppress it. Rejected entries in the active journal are always non-inert, because an inert one is compacted or moved to `sequenceConsumed`.

## Source locking (11.3, R16.1, R16.5, R16.32)

- `SourceLock.run` claims the (network, source) key before loading the journal and before the sign-and-persist callback, which reads the sequence.
- Concurrent intents on the same source return `busy`.
- `holdsSource` is true for `pending`, `submitted`, `unknownOutcome` and `rejected`, and false for `sequenceConsumed`, `unresolved` and `needsReview`. This matches the design's Source_Lock rule.
- While the gateway is unreachable, nothing changes the state, so the lock stays held.

## Crash recovery (11.3, 11.5, R16.3, R16.4, R16.16, R16.17, R16.34)

- An entry is inserted only as `pending`, with no attempts and a non-empty envelope, after a codec round-trip check. Persistence failure throws before any relay.
- Each relay first persists an attempt with no outcome. On restart, an open attempt becomes `unknownOutcome` (Uncertain_Relay).
- A retry from `unknownOutcome` needs a status-by-hash `not_found` first.
- An unreadable envelope decodes as empty. The entry then becomes `unknownOutcome` and can never be relayed, only reconciled by hash and sequence (R16.17).
- The capacity test interrupts every persistence boundary and checks that the state stays recoverable.

## Journal durability (11.4)

- Writes go through `StellarAccountStore._write`, which reads back and compares. The test `silent write loss` rejects a dropped write.
- Journal access shares the removal and reset queue and wallet generation, so removal or reset supersedes in-flight writers.
- Every transition is compare-and-swap against the full persisted entry, so late or concurrent replies cannot overwrite another attempt or revive a compacted entry.
- Compaction writes the archive first, then removes the active entry. A crash between the two is repaired on next access.
- Physical durability remains task 11.13: process kill during a Keychain or Keystore write, value-size limits at the bounds, and restart read-back on one Android and one iOS device. This review does not replace that gate.

## Capacity and compaction (11.4, 11.6, R16.19, R16.20, R16.36)

- Active bound: 32 entries or 128 KiB per identity and network. Archive bound: 2,000 records or 512 KiB. Retention: 90 days. All match the design's capacity table.
- A full active journal fails closed for new transactions and never evicts an open entry. Both the count and byte bounds are tested.
- Terminal records keep identity, hash, sequence, summary, outcome, terminal time, fee and superseding transaction, and drop the envelope bytes.
- Pruning removes records past retention, then the oldest by count and bytes. The new record must survive compaction, or the transition fails.

## Retry limits (11.7, R16.6, R16.21)

- At most 4 relayed attempts of the identical persisted bytes, never at or after `maxTime`, with backoff 2 s, 4 s, 8 s or the gateway's `retryAfterSeconds` if larger.
- `in_flight`, `unknown` with `relayAttempted:false`, and non-uncertain gateway errors count as no attempt.
- An unclassified transport error keeps the attempt counted (`lost_response_counts_across_restart` gives 4 attempts and no further relays).
- Every submission carries the expected hash and Intent_ID (transport, task 9.13).

## Sequence reconciliation (11.3, 11.7, R16.10 to R16.15, R16.27 to R16.29)

- Status by hash `success` gives `confirmed`. `failed` gives `failed`, with the fee charged.
- A coherent sequence observation with `sequence >= entry` gives `sequenceConsumed`, then up to 4 sequence lookups with backoff:
  - this hash gives confirmed or failed;
  - another hash gives `superseded`, with that transaction's details;
  - exhaustion gives `unresolved`, never a terminal outcome.
- Expiry needs one observation with close time after `maxTime` and sequence below the entry's. An absent source account after expiry gives `unresolved`, not expired.
- Unresolved entries re-check at 1, 5, 15 and 60 min, then every 6 h. After 7 days they become `needsReview`, re-checked daily, and later evidence still moves them to a terminal state.
- `markReviewed` exists for R16.31; the UI is a later task.

## Emergency shutdown and rollout pause (11.7, R16.18, R22.11, R22.12)

- `RelayMode.shutdown` stops the timer tick and `poll`, and is checked again between every network call. No requests are made and records stay unchanged.
- `observeOnly` (rollout pause or maintenance) allows status, sequence and lookup reads but no relay. A late failure is still recorded.
- Re-admission after shutdown needs a completed reconciliation (`StellarAdmissionService.canTransact`, task 9.9).

## R16.9 and Property 24: rejected but still executable entries

- **Discrepancy.**
  - R16.9 required releasing the Source_Lock as soon as a Definitive_Rejection was recorded.
  - R16.35, the design's Source_Lock rule and Property 24 keep a rejected entry observed and the lock held while it is not Envelope_Inert, then correct it to confirmed or failed if it later applies.
  - The implementation follows the design: `holdsSource(rejected) == true`, and only an inert observation compacts it or moves it to `sequenceConsumed`.
- **Resolution: the design is correct.**
  - Releasing the lock early would let a new transaction read the same sequence number while the rejected envelope could still be applied before its `maxTime`. That risks a duplicate payment, or a failed replacement that cannot be told apart.
  - The cost is at most the 300 s Validity_Window plus one observation.
- Requirements Revision 10 amends:
  - R16.9: keep the lock while the entry is not Envelope_Inert, and release it as soon as an observation proves it inert;
  - R16.5: add `rejected` to the lock-holding states.
- No Shared_Contract or design change is needed.
- The auth-class rule is implemented as the design table states. `txBAD_AUTH`, `txBAD_AUTH_EXTRA` and `txNOT_SUPPORTED` are definitive only when no earlier attempt was relayed. `txMALFORMED` is always definitive. Every other code is non-definitive.

## Notes (non-blocking)

1. **Remaining journal scripts.** 14 of the 21 scripts are covered by synthetic tests rather than replayed:
   - `double_tap`, `concurrent_sends_same_source`, `crash_before_attempt_record`;
   - `different_transaction_consumed_sequence`, `superseded_entry_releases_lock`, `coherent_expiry`, `stale_account_new_ledger_race`;
   - `unresolved_escalates_to_needs_review`, `needs_review_late_failure`, `duplicate_intent_warning`, `unreadable_envelope_bytes`;
   - `reconciliation_during_rollout_pause`, `reconciliation_during_full_maintenance`, `emergency_shutdown_stops_reconciliation`.

   A script driver for all 21 would tie the state machine directly to the independent data.
2. **Damaged journal file.** A journal file that fails to decode blocks every journal operation for that wallet and network. New sends are refused (fail closed), but reconciliation and display also stop. The app needs a visible error and a recovery or support path before testnet enablement.
3. **Pre-dispatch policy change.** If policy changes to shutdown or pause after the attempt is recorded but before dispatch, the attempt becomes `notRelayed` and the entry moves to `unknownOutcome`, so the next relay needs a hash check. That is conservative and correct.
4. **Lock scope.** `SourceLock` keeps its in-process owners in a static map, and the persisted journal stays authoritative across restart. Cross-process locking is not needed on mobile.

## Frozen contract

Unchanged. The `openapi.yaml` blob is still `08e8df14b3a416e22ca379c1b192e7a1ef0a9ef0`.
