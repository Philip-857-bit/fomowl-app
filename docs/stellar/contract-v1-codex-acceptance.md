# Codex core and Flutter review — 2026-12-26

## Current decision — 1.0.0-draft.3

**Accepted for offline core and Flutter implementation after Task 3.**
The reviewed `stellar.wallet.v1` OpenAPI document is 57,143 bytes with SHA-256
`570B6DB0BBE2CEE6965413E2BDC19C3198B4C146E1FF2AE24F58093638326896`.
All seven working-tree digests matched Antigravity's final draft.3 acceptance
provided by the product owner. Kiro may record this decision against a backend
commit containing that snapshot. There was no such commit at review time.

I reran generation in check mode (26 files, no drift) and contract validation
(152 cases across 12 operations). Five additional reference-model checks passed
for empty history, five incoming-only pages, a failed match on page two, passing
the target, and reaching the oldest record above the target. The last three
included sequences outside JavaScript's safe integer range. The scan reason,
nullable minimum, source filter, failed transactions and separate balance
loading resolve the previous review. Live gates remain in force.

### Preserve the accepted bytes at freeze

The backend's local `core.autocrlf=input` converts all 1,619 CRLF line endings
in this YAML to LF on ordinary staging. That would create a 55,524-byte blob
with SHA-256 `7CE29353C9F208DCF61AC50476756ED58CAB3262BA2A70942D0D83EDE8768BCB`.
This identifies the conversion only. The joint sign-off is for the 57,143-byte
snapshot above. Preserve it with a file-scoped Git attribute or explicitly
stage that path with `git -c core.autocrlf=false add -- docs/contracts/stellar/v1/openapi.yaml`.
Verify the staged blob before committing and the committed blob afterwards.
The expected Git blob ID in this repository is
`08e8df14b3a416e22ca379c1b192e7a1ef0a9ef0`. Record the snapshot commit in
the register in a subsequent commit. Do not change global Git settings.

## Historical decision — 1.0.0-draft.2 (superseded)

**Accepted for the client wire interface:** `stellar.wallet.v1`, revision
`1.0.0-draft.2`. Reviewed OpenAPI file SHA-256 (working-tree bytes)
`C284179ACF9598F658D59CAC7EC18E27FFC107D5BAF4DC58B4CABFAB58673672`.
No backend commit ID existed at review time. Kiro owns the register and should
link this decision to the exact reviewed snapshot. Re-review semantic changes.
This acceptance does not freeze the package or authorize implementation, a
release or live transactions. Antigravity must independently review draft.2.

I reran `node generate.mjs --check` (25 files, no drift) and
`node validate-contract.mjs` (141 cases across 12 operations). Accept the three
new error codes, the 202 in-flight response, and the four possible relay
attempts including the first dispatch. Keep ambiguous dispatches counted and
reuse only the original bytes. Require exact ledger evidence for the account
sequence. Keep fee percentiles advisory and the fresh network floor mandatory.

## Before the checkpoint

- Kiro: correct the discovery reference model. Pending breaks a consecutive
  unused run and stays queued. Never count across an unknown index. A saved
  index resets the run without restoring it again. Test saved index 0, unused
  1–4, pending 5, unused 6, funded 7. Discover 7, keep 5 pending and test
  resolution to used and unused. Apply to catch-up too. Regenerate fixtures.
- Kiro: sync stale revision labels and providers.md with the now-present
  backend docs/integrations/stellar-providers.md. Add an exact-ledger header
  lookup case and mismatched-ledger failure. Verify the selected Horizon fee
  fields against actual provider responses before binding any percentiles.
- Antigravity: record only verified B19 and B24 evidence. Public endpoint
  responses do not establish authenticated plan access or production Redis
  topology. HTTP 405 alone does not establish a successful asynchronous relay.
  Keep unconfirmed deployments in shared-coordination-required mode.
- Core planning tasks 2.1 and 2.5 are recorded in local owllet-core commit
  b0406c1935f180138491d69289d8ee58907e65d9 on feat/stellar-core, based on
  9918187371812e059bb4a6a07b8550c33318f43c. Version 0.3.0 is planned only.
