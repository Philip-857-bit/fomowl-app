# Dependency modernization review

29 December 2026 · Local validation only · Release pending

Reviewed heads on `feat/deps-modernization` were core `2f468c9`, Flutter and its adapter `a9a21f6`, and backend `13ae503`. The original Flutter workspace has separate uncommitted discovery work.

## Compatibility evidence reported by Kiro

Kiro compared core `4a56e1e` with `2f468c9` using public test material. The following results come from its handoff. Codex did not rerun these suites during this review.

- All 137 compared values matched, covering recovery seeds, addresses, signatures, signed transactions and vault records.
- Eight legacy EVM, Solana, TRON and Stellar vaults opened and produced matching exports. Wrong wrapping keys were rejected.
- All 18 Rust passcode cases matched. The Dart fallback matched the Rust output.
- Core tests passed (133), as did the native consumer self-test, adapter tests (38) and focused Flutter suite (256).
- Add independent nested and array EIP-712 known-answer tests. Rerun discovery after combining the wallet service imports with the modernization changes.

## Checks reproduced by Codex

- All three modernization checkouts were clean at the heads above. Each lockfile contained both `crypto-bigint 0.5.5` and `0.7.12`. In each checkout, `cargo tree --offline --locked --all-features -i crypto-bigint@0.5.5` exited successfully with no active path on the Windows host. This does not cover every release target. The reported lockfile audit failure remains open.
- The backend merchant release script passed. The Stellar freeze check verified all 16 files and OpenAPI blob `08e8df14b3a416e22ca379c1b192e7a1ef0a9ef0`.
- The backend migration directory matched `feat/stellar-gateway`. Commit `6c8a6cc` introduced migration 20261228010000, `13ae503` removed it, and `8be7146` preserved it on a separate branch.
- Applying the original 20261214010000 merchant KYB SQL to in-memory SQLite accepted a synthetic COMPANY row and rejected an otherwise equivalent STARTER_BUSINESS row on the company_type check. The existing test in `src/services/merchant/kyb_tests.rs` expects STARTER_BUSINESS. The merchant release script passing does not cover this regression.

## Before integration

1. Check migration version 20261228010000 and its checksum in each shared database's migration history. No shared database was inspected. Preserve applied migration history and strict checksum checks. If never applied, prefer an in-place PostgreSQL constraint change with a separate SQLite compatibility path. Test clean startup, upgrade, restart, row preservation, constraints, grants, ownership and RLS on disposable databases.
2. Resolve the lockfile audit finding through the dependency or a separately approved governance decision. No exception was added. Check the active graph for each release target.
3. Run the modernized backend binary tests, including signing, PalmPay, merchant KYB and Stellar history, and a clean remote core pin resolution plus Android and iOS builds. Earlier PR 79 results cover a different commit.

## Follow-up at backend dd02c2d

The new 20261229010000 migration replaces the PostgreSQL table rebuild with an in-place constraint change and provides separate SQLite SQL. Codex ran the original KYB migration and the SQLite companion in memory with foreign keys enabled and a synthetic parent merchant. The old schema rejected STARTER_BUSINESS. The upgrade retained all 22 values of a COMPANY row and both named secondary indexes, accepted STARTER_BUSINESS, and rejected an invalid type and a missing parent. This was a focused SQL test, not a SQLx startup run.

**PostgreSQL review remains open.** Lines 10–25 of the new migration iterate over every single-column CHECK on company_type. This can silently drop unrelated restrictions. Target the original enum check specifically, fail on unexpected definitions, and test with an independent check and a real test grant. The ignored PostgreSQL test in src/db.rs requires explicit execution against a disposable database. The Rust workflow currently lacks that step. Shared-environment application of 20261228010000 remains unknown.

Commit d157782 changes Bitcoin bill test time references. Antigravity reported three consecutive passing library runs. Codex did not rerun the Rust suite or connect to a shared database.
