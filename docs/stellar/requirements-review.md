# Stellar MVP requirements review

Reviewed the 26 requirements in the parent workspace's `.kiro/specs/stellar-native-integration/requirements.md`. Revise requirements before design. These are engineering recommendations. Keep commercial commitments, subsidy budgets and release approvals open for the product owner.

## Changes needed before design

1. **Separate history from discovery (R17, R18, D8, B5).** Treat 90 days as a proposed display window. An absent pubnet account plus no records in a truncated window cannot establish that the address was never used. Define separate evidence for current existence and historical activity, with coverage bounds and an explicit incomplete result. Require proof of coverage for a negative historical result or explicitly narrow the recovery guarantee with product approval. Do not count unknown results toward the unused gap. Preserve positive evidence from any chain and let other chains recover during a Stellar outage. Do not run pubnet discovery when policy forbids it or block non-Stellar recovery. Define a separate catch-up scan when enabled later. Test a merge older than 90 days, a disabled rollout, retry after timeout, and another chain with a positive result.

2. **Prevent duplicate payments across restarts (R4.9, R16, R19, R22).** Serialize all outgoing operations including ChangeTrust per network and source before reserving a sequence. Atomically persist a protected replayable envelope, expected network-bound transaction hash, intent identifier, sequence, expiry and pending state before the first network call. Alternatively specify reconciliation only after restart if exact bytes are unavailable. Match the expected hash in both app and gateway. A crash after submission, missing hash, consumed sequence, provider lag or lost history must never trigger an automatic replacement. Distinguish definitive rejection from unknown outcome. If the sequence was consumed but the hash cannot be resolved, require alternate lookup or explicit unresolved-state guidance. Define safe retention, pruning, user removal warnings and read-only reconciliation during a rollout pause. Test double taps, concurrent sends, crash before and after relay, a late success and a different transaction using the sequence.

3. **Make network and intent checks executable (R1.9, R15, R16.11, R19).** A classic envelope has no standalone network field. Require gateway verification of the allowed source signature under the route's network passphrase before relay. Compute the Stellar transaction hash from the signature payload, not the serialized signed envelope. Reject wrong-network fixtures before forwarding. For MVP use exactly one supported operation per intent with no alternate operation source. Explicitly bind ChangeTrust issuer, code, limit and add/remove action. Reject unsupported envelope types and preconditions. Test wrong network, altered trustline limit and extra operations.

4. **Resolve asset and receive conflicts (R6, R8, R10, D2, D3).** R10.3 requires a destination trustline while R10.8 permits returning funds to the issuer. Recommend blocking issuer returns in MVP, including a muxed address whose base account is the issuer. If enabled later, make this an explicit exception with a burn warning. Enforce the verified allowlist on send and trustline creation, including QR and deep-link entry. Pin Circle's per-network issuer identities independently of gateway metadata. Show unverified holdings read-only. Offer USDC setup separately from a receive address until active with an authorized line and available capacity. Test counterfeit USDC, unauthorized and full lines, and issuer destinations.

5. **Close memo and preflight gaps (R9–R13).** Require current destination and trustline evidence for issued assets as well as XLM. Block unavailable or stale required checks. A memo cannot bypass an unavailable account lookup. For flagged destinations reject none and empty text, preserve numeric ID zero, and treat numeric text such as 00042 distinctly from ID 42. Validate exact UTF-8 bytes, never trim a supplied memo silently, and reject conflicting M-address plus memo instructions from all input sources. Explain that this is Owllet policy. Specify per-field canonical representation for ID and hash displays. Test QR conflicts, changed flags before signing and blocked sends after a failed refresh.

6. **Separate offline display from rollout and storage (R1, R2, R4, R5, R22).** Define when a previously admitted wallet can display its address offline, when stale policy blocks actions, and what happens on first use without capabilities. Keep activation separate from spendability. A reserve-only active account can receive XLM. Require a fresh ledger minimum before proposing activation. Preserve legacy numeric EVM keys while rejecting unknown families. Keep Stellar custody isolated from legacy address maps. Test downgrade, re-upgrade, lock during provisioning, zero spendable balance and offline launch.

## Decision proposals and handoff

- D1 use stellar:pubnet and stellar:testnet for wallet routes. Preserve existing merchant identifiers. Keep any alias at an explicit compatibility boundary only.
- D2–D7 adopt XLM and Circle USDC, read-only unverified holdings, hex hash input, no memo with M-addresses, acknowledgement for unflagged memo-less payments, and device-built XDR.
- D8 ask Antigravity for a read-only provider comparison covering historical completeness, merged accounts, indexing delay, retention, rate budgets, cost and outage handling. Do not select a paid provider here.
- D9–D15 retain the proposed conservative defaults. Align R21.2 with the proposed pre-beta translation deadline. Distinguish recognizing externally sponsored balances and incoming activity from initiating sponsorship or fee bumps.
- B7 use [Circle's published issuer table](https://developers.circle.com/stablecoins/usdc-contract-addresses) for public and test networks. Record network, issuer and retrieval date. Independent sign-off remains pending.
- Extend R26 with independent negative and restart fixtures for the six items above. Verify fixtures against a second implementation. Define which checks block design, parallel implementation, testnet and mainnet separately.

## References

- [Stellar transaction XDR and signature payload](https://github.com/stellar/stellar-xdr/blob/master/Stellar-transaction.x)
- [RPC transaction retention](https://developers.stellar.org/docs/data/apis/rpc/api-reference/methods/getTransaction)
- [Stellar payment and issuer semantics](https://developers.stellar.org/docs/learn/fundamentals/transactions/list-of-operations)
- [SEP-29 memo checks](https://github.com/stellar/stellar-protocol/blob/master/ecosystem/sep-0029.md)

Revise only requirements.md. Return a change summary by requirement ID and list remaining owner decisions. Stop for review before design, tasks or implementation.
