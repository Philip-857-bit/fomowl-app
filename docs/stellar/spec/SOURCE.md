# Spec copy source

These files are version-controlled copies of the Kiro spec `stellar-native-integration` (R25.3). The parent workspace that holds the original is not a Git repository (B11), so this directory is the tracked record.

| File | Source | SHA-256 at copy |
| --- | --- | --- |
| `requirements.md` | `.kiro/specs/stellar-native-integration/requirements.md` (Revision 10) | `95e80bd26153eb44008c7c964fa7c46bd19369c5932a84375f510633d0d308c9` |
| `design.md` | `.kiro/specs/stellar-native-integration/design.md` (design revision 7) | `91dd999e451b8590e97c6c5451a78e3b5497af537a421e377005da54b46e7511` |
| `tasks.md` | `.kiro/specs/stellar-native-integration/tasks.md` | `e8d337a411e8a1260cc5e37362d082ba9e1c049c4c99e8e10b9f0f5be58e2308` |

- Task checklist refreshed after independent review of core commit `0a81844` (tasks 4.1 through 4.5 and 4.23).
- Copied: 2026-12-26 by Kiro, when completing the contract-freeze checkpoint (task 3), before any implementation.
- Spec ID: `bc0b648d-2651-4dc7-bfae-79bcb4a0d397`.
- The `.kiro` original stays the working copy. Refresh this directory and the hashes whenever the original changes; a hash mismatch means this copy is stale.
- Shared_Contract v1 lives in `backend/docs/contracts/stellar/v1/` (revision 1.0.0-draft.3, accepted by Codex and Antigravity and frozen in backend commit `06d6e9a0f6ff04df949e69e7f8dd37b55878f9b0`).
- `requirements.md` keeps the CRLF line endings of the original; it is committed with `core.autocrlf=false` so the recorded hash matches the committed bytes.
