# Stellar Flutter review — tasks 11.8–11.9 (commit 6934a14)

Reviewer: Kiro (independent validation). Date: 2026-12-28.
Reviewed: `fomowl_wallet` `feat/stellar-native` commit `6934a14` (history codec, pager, journal merge, Property 30), plus the backend history parser in `backend-stellar` at `8b771c8`.
Result: no blocking findings in the app; tasks 11.8 and 11.9 marked complete. One backend defect (H-1) must be fixed before testnet history is relied on. It blocks Checkpoint 8.

## Verification

| Check | Result |
| --- | --- |
| `flutter test --concurrency=1 test/stellar/history test/stellar/submission test/stellar/account` | Pass, 62 tests (history 8: merge property 2, service 6) |
| `flutter analyze` on the 8 Dart files in the commit | No issues |
| `dart run tools/module_size_report.dart --base 1391e9d` | Pass, 45 new modules, none over 300 lines (`stellar_history_service.dart` 178) |

Independent fixture: `compatibility/storage-and-policy.json` case `balances_independent_of_history` passes.

## History pagination (11.8, R17.1, R17.9, R17.10)

- `refresh()` loads the first page. `older()` first reveals already-loaded rows older than the 90-day Display_Window, then follows `nextCursor`. One request runs at a time.
- Cursors must match the contract's numeric paging-token shape, and a repeated cursor is rejected, so a cyclic provider cursor cannot overwrite loaded rows.
- `truncated`, `coverageLimited`, a failed page or an operation conflict sets `olderMayBeMissing`. A failed page keeps the rows already shown and sets `historyUnavailable`.
- Deviation: the design says to request `since = now − 90 days`. The service instead applies the window locally so the provider cursor stays usable for older pages. Rows shown by default are the same (R17.9). Accepted.

## Merge idempotence (11.9, R17.5, Property 30)

- Rows are keyed by `(transactionHash, operationIndex)`. Active journal entries and compact terminal records use index 0, because every Owllet transaction has exactly one operation.
- A ledger item replaces the local row for the same key and keeps the local identity. A pending local entry stays visible regardless of the display window.
- A second, different item with the same key is not merged. It sets `conflictingOperations` and `olderMayBeMissing`.
- Property 30: 256 generated overlapping pages and journal snapshots give exactly one row per operation, and merging again gives the same result.

## Memo fidelity (R17.4, R11.14)

- Memo type and value are kept exactly as recorded: text, including non-UTF-8 raw bytes through `memoValueBase64`; `id` as a validated u64 decimal string; hash; and `return`. Text over 28 bytes is rejected.
- Muxed IDs on source and destination, failed transactions and fee charged are preserved (R17.3, R17.6).
- CreateAccount to this account is marked as an activation receipt (R17.7).
- History addresses are a separate type and are never converted to a signable operation.

## Network isolation (R17.8)

- A pager is scoped to (wallet identity, network, account).
- Construction fails before any fetch if the transport's wallet or the journal store's wallet or network differs.
- Items are decoded with the pager's network, and the merge drops journal records for other networks or sources.
- Removing the wallet invalidates the pager and its pending reads through the journal generation.

## Damaged journal handling

- If the secure journal cannot be read, the view still shows remote history, sets `journalUnavailable` and never clears, repairs or rewrites the journal.
- New sends stay refused, because the journal store fails closed.
- A later readable journal clears the flag.
- This partly addresses note 2 of `flutter-review-10.14-11.7.md`: history and display continue. Reconciliation still stops for that network, and a user-visible recovery path is still needed before testnet.

## Balance independence (R17.11, R17.12)

- The history service has no dependency on account state or discovery.
- The fixture test confirms that balances are shown from account state without waiting for history, and that a truncated or failed history never changes them or counts as discovery evidence.

## H-1 Backend operation index (blocking for Checkpoint 8 and testnet history)

- `backend-stellar/src/services/stellar/horizon_history_parse.rs` sets `operation_index: 0` for every Horizon operation record.
- R17.2 requires the real operation index, and the contract defines `operationIndex` as an integer ≥ 0. A transaction with several operations involving the wallet would therefore produce duplicate keys, for example a batched exchange withdrawal or a multi-operation incoming transaction.
- The app fails safe: it keeps the first item, drops the others, and shows "older history may be missing". So balances are unaffected, but those payments are missing from history.
- Fix (Antigravity): derive the 0-based index from the Horizon operation `id`. That is a TOID whose low 12 bits hold the 1-based operation order, so `operationIndex = (id & 0xFFF) − 1`. Reject a record where this cannot be derived. Add a parser test with a multi-operation transaction.
- The frozen contract fixtures use only single-operation transactions at index 0, so conformance did not catch this. A multi-operation example belongs in the backend's own parser tests. The frozen fixture set is not changed.

## Notes (non-blocking)

1. Our own transactions are matched to ledger rows at index 0. This is correct only while Owllet builds single-operation transactions (R15.1). Revisit the journal key if multi-operation transactions are ever added.
2. A `superseded` or `expired` terminal record shows its local outcome until a ledger row exists. A superseding transaction appears as its own row when history includes it.

## Frozen contract

Unchanged. The `openapi.yaml` blob is still `08e8df14b3a416e22ca379c1b192e7a1ef0a9ef0`.
