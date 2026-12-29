# Stellar backend review — dependency remediation c2666cb

Reviewer: Kiro (independent validation). Date: 2026-12-28.
Reviewed: backend `feat/stellar-gateway` commit `c2666cb` in `backend-stellar` (on top of `7b0c279`).
Method: lockfile, manifest and source inspection; `cargo audit --no-fetch` (RustSec `bc59f0e1`) and offline `cargo tree`. No backend compile, at the user's request.
Result: the compatible updates are correct and scoped. Checkpoint 8 stays open. There is still no fmt, Clippy or test evidence for this commit, and the backend audit step still fails.

## Dependency changes

| Package | Before | After | Advisories cleared |
| --- | --- | --- | --- |
| actix-web | 4.13.0 | 4.25.0 (`cookies` replaced by `cookies-0_18`) | RUSTSEC-2026-0447 |
| actix-http | 3.20.0 | 3.24.0 | 0446, 0448, 0455, 0552, 0553, 0554 |
| actix-files | 0.6.10 | 0.7.11 | 0443 |
| cookie | 0.16.2 | 0.18.4 (0.16.2 no longer locked) | 0594 |
| url / form_urlencoded | 2.5.8 / 1.2.2 | 2.5.9 / 1.2.3 | 0592 |
| quinn-proto / quinn-udp | 0.11.18 / 0.5.14 | 0.11.19 / 0.5.16 | 0523, 0524, 0538 |

- `Cargo.toml` changes only the `actix-web` requirement and feature and the `actix-files` requirement. No source or test file changed.
- The other lockfile changes are transitive dependencies of those packages, confirmed with `cargo tree -i`:
  - removed: `actix-router` 0.5.4, `actix-server` 2.6.0, `actix-web-codegen` 4.3.0, `http-range` 0.1.5, `impl-more` 0.1.9, `socket2` 0.5.10, `v_htmlescape` 0.15.8;
  - added: `syn` 3.0.12 and `actix-web-codegen` 4.8.0 (from actix-web), `hashify` 0.3.3 (from actix-http), `derive-new`, `v_escape-base`, `v_html5escape` and `v_htmlescape` 1.1.0 (from actix-files).
- Exactly one `actix-http` (3.24.0) and one `cookie` (0.18.4) are locked, so no other crate re-enables the old versions.
- `src` uses no `actix_web::cookie` API. `actix_files` is used only for `Files::new("/media", "./uploads")` and `Files::new("/static", …)`. The 0.7 hidden-file fix applies to `/media`.
- `StellarBody` reads the raw `dev::Payload`, so actix request decompression does not bypass its 16 KB limit.
- Non-blocking: the `Cargo.toml` comment about h2 0.3.27 looks stale, because only h2 0.4.20 is locked. Keep HTTP/2 disabled until that is reviewed.

## Frozen contract

No file under `docs/contracts` changed since `3cae3be`. The `openapi.yaml` blob is still `08e8df14b3a416e22ca379c1b192e7a1ef0a9ef0`. The tree is clean.

## Audit result

`cargo audit --no-fetch` in `backend-stellar` (with its `.cargo/audit.toml`): 3 vulnerabilities and 19 warnings, matching `ci-regression-validation.md`.

- RUSTSEC-2026-0387 crypto-bigint 0.5.5
- RUSTSEC-2026-0620 curve25519-dalek 4.1.3
- RUSTSEC-2026-0459 libsqlite3-sys 0.30.1

Correction to Kiro's previous review: the 19 vulnerabilities reported there came from running `cargo audit --file` outside the repository, which skipped the backend's `.cargo/audit.toml`. With the configuration, the `7b0c279` baseline is 16.

`rust.yml` ends the `audit` job with a plain `cargo audit`, so that job fails today. Its install step also runs `cargo install cargo-audit --locked --force` with no version pin, unlike the core's 0.22.2 pin.

## Existing audit exceptions (`.cargo/audit.toml`, unchanged by c2666cb)

| Advisory | Recorded reason | Kiro's finding |
| --- | --- | --- |
| RUSTSEC-2023-0071 rsa (Marvin timing) | "Transitive via sqlx-mysql … unused at runtime" | **Incorrect.** `rsa` 0.9 is a direct dependency (`Cargo.toml` line 42, added in `1e584a7` for PalmPay). `src/routes/cash_in/palmpay.rs` loads an RSA private key and signs PKCS#1 v1.5 SHA-1 requests in production. Practical risk is low, because the attacker cannot choose the signed messages or obtain a decryption oracle. But the exception must be rewritten with the real reason and an owner, or the signing moved to a constant-time implementation. Outside Stellar scope |
| RUSTSEC-2024-0437 protobuf recursion | Prometheus stack; no untrusted protobuf input | Plausible; not re-verified |
| RUSTSEC-2026-0235 rkyv | `rust_decimal` optional feature not enabled | Consistent: `cargo tree -i rkyv` on the host target prints nothing (`--target all` could not run offline). The explaining comment sits above `ignore =` instead of next to the ID; reorder it |

## Do the three remaining advisories need separate release gates?

None needs a new Stellar-specific gate. Each needs a recorded, time-bounded decision, because Checkpoint 8 requires `cargo audit` evidence and the CI step fails until the decision exists.

- **curve25519-dalek RUSTSEC-2026-0620.**
  - Reached through `ed25519-dalek` 2.2.0: Stellar envelope verification (`verify_strict`), Solana verification and the backend's Solana hot-wallet signing (`cashin/solana_signing.rs`, `solana_funding.rs`, `cashin_admin.rs`).
  - In 4.1.3 the AVX-512 path needs a nightly compiler. CI and the Dockerfile pin Rust 1.100.1 stable, and no workflow sets `RUSTFLAGS`, `target-cpu` or a `curve25519_dalek_backend` override. So it is not reachable, even on AVX-512 cloud CPUs.
  - Already covered by live gate B9 (independent signing review). Keep it there.
  - Add an audit exception with that rationale and a CI check that the toolchain stays stable with no such overrides.
- **crypto-bigint RUSTSEC-2026-0387.**
  - Reached through `k256`/`elliptic-curve`. The backend holds a hot EVM key and signs with Alloy `PrivateKeySigner` (`services/referral_payouts.rs`).
  - The Stellar gateway holds no keys (R3.8), so this is not a Stellar gate. It is a pre-existing risk owned by the referral-payout service.
  - The fix needs the major `k256` 0.14 / Alloy migration. Record an owner-approved, time-bounded exception, and track either that migration or moving payout signing to libsecp256k1.
- **libsqlite3-sys RUSTSEC-2026-0459.**
  - CVE-2026-119375 needs local access and a database file plus `-wal` file written by a less trusted party.
  - Production is PostgreSQL. But `db.rs` falls back to `sqlite://fomowl_data.db` when `DATABASE_URL` is unset, so a misconfigured deployment would quietly run on bundled SQLite.
  - Not a Stellar gate. Record an exception tied to the planned `sqlx` 0.9 migration. Recommend, in a separate backend change, failing startup in production when `DATABASE_URL` is missing or names SQLite.

All three, and the rsa exception, are baseline backend issues that are likely also present on `develop`. Track them in the backend's own risk register so that `develop` and the Stellar branch use one policy.

## Regression coverage

- The commit adds no tests. That is expected for a lockfile update, but actix-web moves twelve minor versions, actix-http four, and actix-files a 0.x minor (a breaking release by Cargo rules).
- `ci-regression-validation.md` states that `cargo test --locked`, strict Clippy and `cargo audit` are "queued" for the CI runner. No results are recorded.
- Required for Checkpoint 8 on `c2666cb` or later:
  - `cargo fmt --check`;
  - `cargo clippy --all-targets --all-features --locked -- -D warnings`;
  - the full `cargo test --locked`, including the Stellar integration tests for the 413 envelope (B-9), the validity window (R-2) and Ankr health (R-1);
  - `cargo audit`, clean apart from the documented exceptions;
  - the container build;
  - confirmation that merchant, Centiiv, PalmPay cash-in, `/media` and `/static` file serving and Bitcoin behavior are unchanged.
- The live gates B19, B22 live relay, B24, B7, B8 and B9 remain unchanged.
