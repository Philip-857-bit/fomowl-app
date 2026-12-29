# Requirements Document

## Introduction

This specification adds native Stellar support to the Owllet self-custody wallet. Each seed wallet account gets its own Stellar G-address, derived and signed on the device through the shared Rust core. The Owllet backend is a public-chain data and submission gateway and never holds wallet secrets. The MVP covers XLM and verified issued assets (starting with Circle USDC) on the Stellar public network, with testnet for internal validation only.

This is the master requirements document. It is a planning artifact. No code, dependency, workflow, deployment, secret or live transaction is created or touched by this document.

Current revision: 10 (2026-12-28). Revision 2 addressed the six findings in Codex's review, `fomowl_wallet/docs/stellar/requirements-review.md`; later revisions are listed in the revision history at the end of this document, which records every changed requirement.

### Ownership

| Owner | Scope | Repository |
| --- | --- | --- |
| Codex | Shared Rust core (`owllet-core`), Rust/FRB adapter, Flutter integration, final integration | `owllet-core`, `fomowl_wallet/` |
| Antigravity | Backend Stellar gateway, provider infrastructure, backend contract tests | `backend/` |
| Kiro | Specification, independent acceptance fixtures, validation planning, signing-review checklist | `.kiro/specs/stellar-native-integration/` plus version-controlled copies (see Requirement 25) |

The system name in each acceptance criterion identifies its owner: `Stellar_Core` and `Owllet_App` criteria belong to Codex, `Stellar_Gateway` criteria belong to Antigravity, and `Validation_Suite` criteria belong to Kiro. `Delivery_Process` criteria bind all three owners.

### Evidence base

The requirements were derived from the following verified sources. Anything not listed here is a proposal, not an existing interface.

Workspace (inspected on 2026-12-26):

- `owllet-core` at `C:\Users\HP\Desktop\owllet-core`, HEAD `9918187371812e059bb4a6a07b8550c33318f43c` on branch `feat/bitcoin-rbf-speed-up`. This matches the pin in `fomowl_wallet/rust/Cargo.toml` (`version = "=0.2.1"`, features `bitcoin`, `signing-session`, `vault`). `fomowl_wallet/rust/SDK_DEPENDENCY.md` states that no v0.2.1 tag exists.
- `owllet-core/src/accounts/derivation/slip10.rs` provides hardened-only SLIP-0010 Ed25519 derivation (`slip10_ed25519_master_key`, `slip10_ed25519_derive_child`), currently used for Solana `m/44'/501'/i'/0'`.
- `owllet-core/src/session.rs` defines an exhaustive, feature-gated `AccountFamily { Evm, Solana, Tron }`. `src/vault.rs` maps families to `"evm" | "solana" | "tron"` in a version-1 AES-256-GCM envelope. Bitcoin uses a separate `bitcoin_session.rs` / `bitcoin_vault.rs` pair. The core contains no Stellar code (no StrKey, XDR, network-ID hashing or Stellar family).
- `fomowl_wallet/lib/services/wallet_service.dart` `_discoverSeedAccounts` scans account indexes 0..19 with a gap limit of 5 unused accounts, checkpoints `from`/`unused`/`added`, stops on `WalletVaultService.isLocked`, and calls `SeedAccountActivityService.hasActivity` and then `BitcoinSeedAccountDiscovery.hasActivity`. Today any incomplete check sets `incomplete = true`, which holds back the `from` checkpoint for all chains.
- `fomowl_wallet/lib/services/bitcoin/bitcoin_provisioning_service.dart` provisions per-wallet custody restart-safely: identity check against the seed, seal, `createIfAbsent`, reopen-and-verify, generation checks through `BitcoinWalletVaultService`, and refusal for `WalletOrigin.imported`.
- `fomowl_wallet/lib/models/chain.dart`: `ChainFamily { evm, solana, tron, bitcoin }`. `ChainFamilyCodec.fromWireValue` and `NetworkKey.familyOf` map any unknown value to `ChainFamily.evm`. Existing callers rely on this default for legacy keys: a null or empty network key, a missing `family` field in stored network entries (`chain.dart` lines 143, 195, 245), and bare numeric chain-ID keys (the legacy `/{chainId}/wallet-tokens` path in `blockchain_service.dart`).
- `fomowl_wallet/lib/models/wallet_account.dart` `_parseAddressesByFamily` decodes stored `addressesByFamily` keys through `fromWireValue`, so a build without Stellar support would decode a `"stellar"` key as EVM. `storage_service.dart` decodes the stored enabled-family list the same way.
- `fomowl_wallet/lib/l10n/`: template `app_en.arb` plus `ar`, `es`, `fr`, `ha`, `ig`, `yo`, `zh`.
- `fomowl_wallet/lib/services/runtime_config_service.dart` and `bitcoin/bitcoin_rollout_service.dart`: `bitcoinEnabled`, `bitcoinTestnetEnabled`, `bitcoinRolloutStage`, `bitcoinRolloutPercent`, and the `BITCOIN_BUILD_AUDIENCE` build gate.
- `backend/` HEAD `4ac78ec` on `develop`. `backend/src/routes/blockchain/networks.rs` defines `NetworkFamily { Evm, Solana, Tron, Bitcoin }` and registers the Bitcoin routes under `/api/blockchain/networks/{networkKey}/...`. `bitcoin_adapter.rs` holds strict validation, HTTPS-only provider URL configuration and `capabilities`. `bitcoin_state.rs` uses `deny_unknown_fields` and `crate::routes::settings::authorize_wallet_request`. `backend/docs/integrations/bitcoin-providers.md` is the contract style precedent.
- Existing backend Stellar usage outside the wallet: the network key `stellar:mainnet` in `providers/router.rs`, `services/merchant/{link_pair,quotes,sessions,execution}.rs` and `routes/merchant/catalog.rs`; the Centiiv `STELLAR` rail and NEAR Intents `stellar:USDC` in `routes/cash_in/`; and `CASHIN_HOT_WALLET_STELLAR` in `config.rs`. `services/merchant/sessions.rs` has a local `valid_stellar` StrKey check. The backend already depends on `base32 = "0.5"` and `ed25519-dalek = "2"`.
- The parent `fomowlwallet/` folder is not a Git repository (`git rev-parse` fails), so this spec folder is not version-controlled.

External references:

- [SEP-0005 key derivation](https://github.com/stellar/stellar-protocol/blob/master/ecosystem/sep-0005.md): SLIP-0010 Ed25519, path `m/44'/148'/x'`, published test vectors.
- [SEP-0029 memo requirement](https://github.com/stellar/stellar-protocol/blob/master/ecosystem/sep-0029.md) and [SEP-0037 directory rationale](https://github.com/stellar/stellar-protocol/blob/master/ecosystem/sep-0037.md).
- [Stellar transaction XDR](https://github.com/stellar/stellar-xdr/blob/master/Stellar-transaction.x): `TransactionSignaturePayload` is the network ID (SHA-256 of the passphrase) followed by the tagged transaction. The transaction hash is the SHA-256 of that payload, so it is bound to the network. A classic envelope carries no standalone network field.
- [Lumens and reserves](https://developers.stellar.org/docs/learn/fundamentals/lumens), [account create](https://developers.stellar.org/docs/build/guides/transactions/create-account), [sponsored reserves](https://developers.stellar.org/docs/build/guides/transactions/sponsored-reserves), [fee sponsorship options](https://developers.stellar.org/docs/build/guides/transactions/fee-sponsorship), [list of operations](https://developers.stellar.org/docs/learn/fundamentals/transactions/list-of-operations).
- [Pooled accounts, muxed accounts and memos](https://developers.stellar.org/docs/build/guides/transactions/pooled-accounts-muxed-accounts-memos): muxed destinations are valid only for Payment, path payments, AccountMerge and Clawback targets.
- [Horizon to RPC migration](https://developers.stellar.org/docs/data/apis/migrate-from-horizon-to-rpc): Horizon is nearing end of life, and some Horizon endpoints have no RPC equivalent.
- [RPC getTransaction](https://developers.stellar.org/docs/data/apis/rpc/api-reference/methods/getTransaction): RPC keeps a bounded history window (stock default 120,960 ledgers, about 7 days) and reports `oldestLedger` with each answer, so `NOT_FOUND` is meaningful only inside that window.
- [Circle USDC addresses](https://developers.circle.com/stablecoins/usdc-contract-addresses), retrieved 2026-12-26: Stellar pubnet `USDC-GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN`, Stellar testnet `USDC-GBBD47IF6LWK7P7MDEVSCWR7DPUWV3NY3DTQEVFL4NAT4AQH3ZLLFLA5`. Independent sign-off is still pending (blocker B7).
- MetaMask first-party Stellar Snap: [`MetaMask/snap-stellar-wallet`](https://github.com/MetaMask/snap-stellar-wallet) (archived, moved to `MetaMask/internal-snaps`). Its manifest requests `snap_getBip32Entropy` on `m/44'/148'` with `ed25519`, a keyring scope of `stellar:pubnet`, BIP-44 index discovery, a 30-second account sync and a 1-hour asset sync. It also publishes a curated asset list (`tokenlists/unified-pubnet.json`). Owllet adopts the derivation path, CAIP-2 style scope and curated-asset approach as references only, not as code dependencies.

Content from external sources was rephrased for compliance with licensing restrictions.

## Glossary

- **Owllet_App**: The Flutter wallet application in `fomowl_wallet/`, including its Rust/FRB adapter in `fomowl_wallet/rust/`. Owned by Codex.
- **Stellar_Core**: The Stellar capability of the shared Rust engine `owllet-core`, consumed by the Owllet_App through the adapter. Owned by Codex.
- **Stellar_Gateway**: The Stellar routes, provider adapters and configuration in `backend/`. Owned by Antigravity.
- **Validation_Suite**: The independent acceptance fixtures, signing-review checklist and validation plans authored by Kiro.
- **Delivery_Process**: The cross-team rules for contracts, branches, ownership, review and rollout that bind Codex, Antigravity and Kiro.
- **Seed_Wallet**: A wallet account with `WalletOrigin.derived`, a `derivationIndex` and a `seedGroupId`.
- **Imported_Wallet**: A wallet account with `WalletOrigin.imported` (private-key-only import).
- **Account_Index**: The non-negative `derivationIndex` of a Seed_Wallet, less than 2^31.
- **Stellar_Path**: The SEP-0005 derivation path `m/44'/148'/{Account_Index}'`, all components hardened.
- **G_Address**: A StrKey-encoded Ed25519 public account ID beginning with `G`.
- **M_Address**: A SEP-0023 muxed account StrKey beginning with `M`, encoding a G_Address and an unsigned 64-bit Muxed_ID.
- **Muxed_ID**: The unsigned 64-bit integer embedded in an M_Address.
- **Base_Account**: The G_Address of a destination; for an M_Address, the G_Address it embeds.
- **Stellar_Network**: One of `pubnet` (Stellar public network) or `testnet` (SDF test network).
- **Network_Passphrase**: The exact passphrase that defines a Stellar_Network's signature domain: `Public Global Stellar Network ; September 2015` for pubnet and `Test SDF Network ; September 2015` for testnet.
- **Network_ID**: The SHA-256 hash of a Network_Passphrase.
- **Stellar_Network_Key**: The Owllet identifier for a Stellar_Network in wallet storage, routes and runtime policy: `stellar:pubnet` or `stellar:testnet`.
- **Merchant_Stellar_Key**: The existing backend identifier `stellar:mainnet` used by merchant, Centiiv and NEAR Intents code.
- **Legacy_EVM_Key**: A network key or family value that existing builds treat as EVM by default: null, empty, a missing `family` field, or a bare numeric chain ID.
- **Signature_Payload**: The XDR-encoded `TransactionSignaturePayload`: the 32-byte Network_ID, followed by the `ENVELOPE_TYPE_TX` tag and the XDR transaction body. It is the input to hashing and is never signed directly.
- **Transaction_Hash**: The 32-byte SHA-256 digest of the XDR-encoded Signature_Payload, shown as 64 lowercase hexadecimal characters. It identifies a transaction on exactly one Stellar_Network, and it is the exact message that Ed25519 signs and verifies.
- **Decorated_Signature**: The envelope signature entry: a 4-byte hint equal to the last 4 bytes of the signer's Ed25519 public key, followed by the 64-byte Ed25519 signature over the Transaction_Hash.
- **Envelope_Inert**: The condition that a Signed_Envelope can never be applied: either an observed account sequence number is greater than or equal to the envelope's sequence number, or an observed closed ledger has a close time later than the envelope's `maxTime`.
- **Stroop**: The smallest Stellar amount unit; 1 XLM = 10,000,000 stroops. All Stellar amounts are signed 64-bit stroop counts with 7 decimal places.
- **Base_Reserve**: The live per-entry reserve read from the latest ledger header (0.5 XLM at the time of writing, changeable by validators).
- **Freshness_Limit**: The maximum age, stated per data type in the Shared_Contract, after which ledger, account, destination or policy data is stale.
- **Subentry_Count**: The account's `num_subentries` (trustlines, offers, signers, data entries; a pool-share trustline counts as two).
- **Minimum_Balance**: `(2 + Subentry_Count + num_sponsoring - num_sponsored) × Base_Reserve`, computed in stroops.
- **Liabilities**: Buying and selling liabilities of the account's XLM balance and of each trustline.
- **Spendable_XLM**: `XLM balance - Minimum_Balance - XLM selling liabilities`, floored at zero.
- **Spendable_Asset**: For an issued asset, `trustline balance - trustline selling liabilities`, floored at zero.
- **Receive_Capacity**: For an issued asset, `trustline limit - trustline balance - trustline buying liabilities`.
- **Trustline**: An account subentry authorizing the account to hold one issued asset identified by asset code and issuer.
- **Asset_Identity**: The pair (asset code, issuer G_Address), or `native` for XLM.
- **Pinned_Issuer**: An Asset_Identity compiled into the Owllet_App build configuration per Stellar_Network, independent of gateway metadata. For MVP these are the two Circle USDC identities in the Evidence base.
- **Verified_Asset**: An Asset_Identity that is both a Pinned_Issuer and present on the Stellar_Gateway's approved list for the same Stellar_Network.
- **Activation_State**: One of `address_available`, `activation_unknown`, `unactivated` or `active`, as defined in Requirement 5.
- **Spendability_State**: For an `active` account, one of `spendable`, `reserve_only` (Spendable_XLM is zero) or `spendability_unknown`, as defined in Requirement 7.
- **Sender_Funded_Activation**: Activation in which an external sender creates the account with a CreateAccount operation and a starting balance of at least the live minimum.
- **Sponsored_Reserves**: The CAP-33 mechanism in which a sponsoring account pays base reserves for another account's entries.
- **Fee_Bump**: A CAP-15 fee-bump transaction in which a separate fee account pays the fee of an already-signed inner transaction.
- **Memo**: The optional transaction memo, one of `none`, `text` (at most 28 bytes of UTF-8), `id` (unsigned 64-bit), `hash` (32 bytes) or `return` (32 bytes).
- **Memo_Required_Flag**: The SEP-0029 data entry `config.memo_required` with value `1` on a destination account.
- **Transaction_Intent**: The user-confirmed, typed description of a transaction: Stellar_Network, source, exactly one operation, destination, Asset_Identity, stroop amount or Trustline limit, Memo, fee limit and Validity_Window.
- **Intent_ID**: A unique identifier created once per confirmed Transaction_Intent and reused across retries and restarts.
- **Validity_Window**: The transaction time bounds; every Owllet-signed transaction has a finite `maxTime`.
- **Signed_Envelope**: The base64 XDR `TransactionEnvelope` of type `ENVELOPE_TYPE_TX` produced by the Stellar_Core.
- **Source_Lock**: The per-(Stellar_Network, source G_Address) serialization that admits one outgoing transaction at a time, including ChangeTrust.
- **Submission_Journal**: Protected local storage holding, for each Signed_Envelope, the exact envelope bytes, expected Transaction_Hash, Intent_ID, Stellar_Network_Key, source, sequence number, Validity_Window and state.
- **Unknown_Outcome**: The state of a submitted transaction whose inclusion or definitive rejection is not yet proven.
- **Definitive_Rejection**: A provider result proving the transaction was not and cannot be applied, as enumerated in the Shared_Contract. Whether a result code is definitive can depend on the entry's relay history: a code that is definitive on a clean first relay may be non-definitive after an earlier relay with an uncertain outcome.
- **Uncertain_Relay**: A relay attempt whose outcome the Owllet_App did not receive as a stable result, including a timeout, transport error, retryable error, or a crash after the attempt was recorded.
- **Submission_Lease**: The gateway's short, owner-checked coordination record that admits at most one in-flight relay per Stellar_Network and Transaction_Hash. It spans all replicas when the existing Redis connection is available and verified, and one process otherwise. It reduces duplicate relays and ambiguous responses; byte-identical envelopes can execute at most once on the ledger with or without it.
- **Account_Completeness**: Whether an account response contains every field required by the Shared_Contract. In Shared_Contract v1 an account response is either complete or `unavailable`.
- **Unresolved_State**: The state of a journal entry whose sequence number was consumed on the ledger but whose Transaction_Hash cannot be matched to any observed transaction. The entry is Envelope_Inert, so it cannot apply later, but its outcome is not known.
- **Needs_Review_State**: The escalated form of Unresolved_State after the escalation period in the Shared_Contract ends without resolution.
- **Duplicate_Intent_Warning**: The warning and acknowledgement shown when a new Transaction_Intent matches the destination, Asset_Identity and amount of an entry in Unresolved_State or Needs_Review_State from the same source.
- **Coverage_Bounds**: The first and last ledger, with close times, that a provider answer is known to cover completely for the queried account.
- **Coverage_Limit**: A permanent limitation of the configured providers: their Coverage_Bounds cannot reach the earliest ledger in which the account could have existed, and retrying will not change that.
- **Historical_Activity_Result**: One of `activity_found`; `no_activity_proven` (Coverage_Bounds include the whole possible account lifetime); `no_activity_in_coverage` (no activity inside Coverage_Bounds that are reduced by a Coverage_Limit); or `unavailable` (a temporary failure such as a timeout, rate limit or provider outage).
- **Discovery_Exclusion**: A persistent, seed-group-scoped set of Account_Indexes that the user intentionally removed, stored outside the temporary discovery checkpoint.
- **Display_Window**: The history period the Owllet_App shows by default: the most recent 90 days, with older pages loaded on request (Decision D8).
- **Seed_Discovery**: The existing seed-recovery scan in `WalletService._discoverSeedAccounts`.
- **Stellar_Catch_Up_Scan**: A Stellar-only scan of already-restored seed groups that runs when Stellar becomes admitted after those groups were scanned without Stellar.
- **Rollout_Policy**: The three Stellar runtime policy fields `stellarEnabled`, `stellarTestnetEnabled` and `stellarEmergencyShutdown`, together with the gateway capabilities. There are no percentage stages and no Stellar-specific build audience.
- **Emergency_Shutdown**: The state in which `stellarEmergencyShutdown` is true. It overrides every other Stellar setting, including maintenance reconciliation allowances.
- **Public_Provider**: A Stellar data provider that Owllet can use without a new paid contract or a dedicated Stellar account: Stellar access included in Owllet's existing provider accounts (Existing_Provider_Credentials), a free tier, or a public endpoint such as SDF's public Horizon and testnet services.
- **Existing_Provider_Credentials**: The backend's existing provider configuration that other blockchain families already use, specifically `ALCHEMY_API_KEY` and `ANKR_API_KEY` in `backend/src/config.rs`, from which `routes/blockchain/helpers.rs` builds provider URLs.
- **Shared_Backend_Infrastructure**: The backend's existing Redis connection manager, shared `reqwest::Client`, runtime config service, Prometheus registry, Sentry integration, rate limiter and wallet-session authentication.
- **Non_Production_Build**: A build whose existing build audience (`BITCOIN_BUILD_AUDIENCE` today) is not `production`.
- **Policy_Admission_Record**: Locally persisted proof that the Rollout_Policy and gateway capabilities admitted Stellar for a wallet and Stellar_Network, with its timestamp.
- **Shared_Contract**: The versioned Stellar_Gateway API schemas, error codes, bounds, Freshness_Limits and fixtures that the Owllet_App and Stellar_Gateway both implement.

## Requirements

### Requirement 1: Network separation and family identity

**User Story:** As a wallet user, I want public-network and testnet Stellar state kept apart, so that I never sign or view funds on the wrong network.

**Owner:** Codex (Stellar_Core, Owllet_App) and Antigravity (Stellar_Gateway).

#### Acceptance Criteria

1. THE Stellar_Core SHALL build the Signature_Payload of every transaction from the Network_ID of the Transaction_Intent's Stellar_Network.
2. THE Stellar_Core SHALL accept only the two Network_Passphrase values defined in the Glossary.
3. THE Owllet_App SHALL scope balances, Activation_State, Submission_Journal entries, history and caches by Stellar_Network_Key.
4. THE Owllet_App SHALL label the Stellar_Network on every Stellar receive, review, confirmation and history screen.
5. WHERE the build is not a Non_Production_Build or `stellarTestnetEnabled` is false, THE Owllet_App SHALL hide the Stellar testnet network.
6. THE Owllet_App SHALL decode `stellar` family values and Stellar_Network_Keys explicitly and SHALL NOT route them through the default-to-EVM branches of `ChainFamilyCodec.fromWireValue` or `NetworkKey.familyOf`.
7. IF a stored or received family value or network key names an explicit family that the build does not recognize, THEN THE Owllet_App SHALL reject it instead of treating it as EVM.
8. THE Stellar_Gateway SHALL reject any Stellar request whose Stellar_Network_Key is not one of the configured Stellar_Networks.
9. WHEN the Stellar_Gateway receives a Signed_Envelope, THE Stellar_Gateway SHALL verify that at least one Decorated_Signature verifies under the source account's Ed25519 public key over the Transaction_Hash derived from the Signature_Payload built with the route's Network_ID.
10. IF no Decorated_Signature on a Signed_Envelope verifies over the route's Transaction_Hash, THEN THE Stellar_Gateway SHALL reject the submission without forwarding it to any provider.
11. THE Owllet_App SHALL continue to decode every Legacy_EVM_Key as EVM.
12. THE Stellar_Gateway SHALL accept Merchant_Stellar_Key only on existing merchant, Centiiv and NEAR Intents paths, and SHALL map it to `stellar:pubnet` only at one documented compatibility boundary.

### Requirement 2: Key derivation and address display

**User Story:** As a seed wallet user, I want my own Stellar address derived from my existing recovery phrase, so that I can receive funds without creating a new backup.

**Owner:** Codex.

#### Acceptance Criteria

1. THE Stellar_Core SHALL derive the Stellar Ed25519 key for a Seed_Wallet from the BIP-39 seed at Stellar_Path using the existing hardened SLIP-0010 Ed25519 derivation.
2. THE Stellar_Core SHALL use the Seed_Wallet's Account_Index as the third hardened path component.
3. THE Stellar_Core SHALL reproduce every G_Address in SEP-0005 Test 1 and Test 2 for indexes 0 through 9 where published.
4. THE Stellar_Core SHALL reproduce the G_Address that MetaMask's Stellar Snap derives for the same public test mnemonic and index, verified by a recorded fixture.
5. IF an Account_Index is negative or at least 2^31, THEN THE Stellar_Core SHALL reject the derivation.
6. THE Stellar_Core SHALL encode G_Addresses as StrKey with version byte, CRC16-XModem checksum and unpadded RFC 4648 base32.
7. WHILE a Policy_Admission_Record exists for the wallet and Stellar_Network, THE Owllet_App SHALL display the stored G_Address and its QR code without any network request and with zero XLM balance.
8. THE Owllet_App SHALL encode the receive QR code as the plain G_Address string.
9. WHEN the user copies the G_Address, THE Owllet_App SHALL copy the exact 56-character G_Address.
10. THE Owllet_App SHALL keep existing EVM, Solana, TRON and Bitcoin addresses for every Account_Index unchanged after Stellar is added.
11. THE Stellar_Core SHALL derive Stellar keys and G_Addresses without any network access.

### Requirement 3: Custody and signing boundary

**User Story:** As a self-custody user, I want Stellar secrets to stay inside the existing local vault and Rust signing boundary, so that adding Stellar does not weaken how my keys are protected.

**Owner:** Codex.

#### Acceptance Criteria

1. THE Stellar_Core SHALL seal each Stellar account key in an authenticated, versioned vault record that binds the Stellar family and the G_Address.
2. THE Stellar_Core SHALL open a sealed Stellar record directly into a scoped signing session that returns only an opaque account handle.
3. THE Stellar_Core SHALL provide no ordinary signing API that accepts or returns a raw Stellar secret key or S-secret StrKey.
4. WHEN the Stellar_Core opens a Stellar record, THE Stellar_Core SHALL re-derive the G_Address from the decrypted key and SHALL fail if it differs from the bound G_Address.
5. IF a Stellar vault record is malformed, tampered with or bound to another family or address, THEN THE Stellar_Core SHALL fail closed without falling back to mnemonic re-derivation.
6. WHEN the application locks, switches wallet, removes a wallet, logs out or resets, THE Owllet_App SHALL revoke open Stellar signing handles and pending opens.
7. THE Stellar_Core SHALL wipe owned secret input buffers on drop in the adapter layer, consistent with the existing `Zeroizing` adapter pattern.
8. THE Owllet_App SHALL send no seed, mnemonic, Stellar secret key, vault record or wrapping key to the Stellar_Gateway or to any third party.
9. THE Owllet_App SHALL require the existing PIN or biometric authentication before a Stellar signing session is opened.
10. WHERE explicit recovery export of a Stellar key is offered, THE Owllet_App SHALL use a path separate from ordinary signing and SHALL require the existing export authentication flow.
11. THE Stellar_Core SHALL isolate the signature algorithm behind a typed signer interface, so that transaction construction, hashing and verification do not depend on how a signature is produced.

### Requirement 4: Provisioning, migration and storage compatibility

**User Story:** As an existing seed wallet user, I want Stellar provisioned automatically and safely, so that my wallet gains a Stellar address after the update without risk to existing data.

**Owner:** Codex.

#### Acceptance Criteria

1. WHEN an unlocked Seed_Wallet is opened and the Rollout_Policy and gateway capabilities currently admit Stellar, THE Owllet_App SHALL provision Stellar custody for that Seed_Wallet's Account_Index.
2. WHEN provisioning Stellar custody, THE Owllet_App SHALL verify that the seed reproduces the Seed_Wallet's existing wallet identity before sealing.
3. WHEN provisioning Stellar custody, THE Owllet_App SHALL write the sealed record only if absent, read it back and reopen it to verify the G_Address before reporting success.
4. IF an existing Stellar record does not match the expected G_Address, THEN THE Owllet_App SHALL fail provisioning for that wallet without overwriting the record.
5. WHEN concurrent provisioning requests target the same wallet, Stellar_Network and Account_Index, THE Owllet_App SHALL coalesce them into one operation.
6. IF the vault locks or the wallet changes during provisioning, THEN THE Owllet_App SHALL abandon the operation without a partial record and SHALL retry after the next unlock.
7. WHERE a wallet is an Imported_Wallet, THE Owllet_App SHALL not offer Stellar.
8. THE Owllet_App SHALL store Stellar custody, public G_Address metadata and Policy_Admission_Records in a dedicated Stellar store and SHALL NOT write Stellar entries into `addressesByFamily` or the enabled-family list.
9. WHEN a wallet is removed or the app is reset, THE Owllet_App SHALL delete that wallet's Stellar custody records, Policy_Admission_Records and cached Stellar state.
10. IF provisioning fails for one wallet, THEN THE Owllet_App SHALL continue provisioning other healthy wallets and SHALL surface the failed wallet's retry state.
11. WHEN provisioning succeeds, THE Owllet_App SHALL persist the public G_Address and a Policy_Admission_Record so the address can be displayed offline.
12. WHEN a build is downgraded to a version without Stellar support and later upgraded again, THE Owllet_App SHALL reuse and verify the existing Stellar records without resealing them.
13. IF a wallet removal or reset is requested while Submission_Journal entries are in Unknown_Outcome or Unresolved_State, THEN THE Owllet_App SHALL warn that pending Stellar transactions may still complete and SHALL require explicit confirmation.

### Requirement 5: Activation state classification

**User Story:** As a user, I want to know whether my Stellar account exists on the network, so that I understand what a sender must do before I can receive or spend.

**Owner:** Codex (classification and UI) and Antigravity (account lookup).

#### Acceptance Criteria

1. THE Owllet_App SHALL classify Activation_State as `address_available` whenever a G_Address is available and no account lookup has completed.
2. WHEN the Stellar_Gateway reports the account as present, THE Owllet_App SHALL classify Activation_State as `active`.
3. WHEN the Stellar_Gateway reports a definitive ledger-observed absence with an observed ledger sequence, THE Owllet_App SHALL classify Activation_State as `unactivated`.
4. IF an account lookup times out, fails, is rate-limited or returns malformed data, THEN THE Owllet_App SHALL classify Activation_State as `activation_unknown`.
5. THE Owllet_App SHALL never classify an account as `unactivated` because of a timeout, transport error or provider error.
6. THE Owllet_App SHALL classify Activation_State independently of balance, so an `active` account with zero Spendable_XLM remains `active`.
7. WHILE Activation_State is `unactivated` or `activation_unknown`, THE Owllet_App SHALL keep the G_Address copy and QR actions available.
8. WHILE Activation_State is `unactivated` and a Base_Reserve within its Freshness_Limit is available, THE Owllet_App SHALL display activation guidance that states the minimum starting balance in XLM.
9. WHILE Activation_State is `unactivated` and no Base_Reserve within its Freshness_Limit is available, THE Owllet_App SHALL display activation guidance stating that the current minimum could not be confirmed.
10. THE Stellar_Gateway SHALL distinguish `found`, `not_found` and `unavailable` account lookup results in the Shared_Contract.
11. THE Stellar_Gateway SHALL return `not_found` only when the provider affirmatively reports the account absent at an identified ledger.

### Requirement 6: Receive guidance and deposit advertising

**User Story:** As a user receiving funds, I want accurate deposit instructions, so that senders and exchanges do not send funds that fail or get lost.

**Owner:** Codex.

#### Acceptance Criteria

1. THE Owllet_App SHALL state that no memo is needed to receive into the user's own G_Address.
2. WHILE Activation_State is `unactivated`, THE Owllet_App SHALL explain that the first deposit must be XLM sent by a sender that supports creating new Stellar accounts.
3. WHILE Activation_State is `unactivated`, THE Owllet_App SHALL explain that the first deposit must be at least the minimum starting balance from Requirement 5.
4. WHILE Activation_State is `active`, an authorized Trustline for the USDC Verified_Asset exists, and its Receive_Capacity is greater than zero, THE Owllet_App SHALL present USDC as receivable.
5. WHILE any condition in criterion 4 is not met, THE Owllet_App SHALL not present USDC as receivable and SHALL explain that USDC deposits sent now will fail or will not be credited.
6. THE Owllet_App SHALL offer USDC setup as an action separate from the G_Address receive screen.
7. THE Owllet_App SHALL not present an M_Address as the user's own receive address in the MVP.
8. THE Owllet_App SHALL present deposit guidance without blocking the copy or QR actions.
9. WHILE Activation_State is `active`, THE Owllet_App SHALL present XLM as receivable regardless of Spendability_State.

### Requirement 7: Reserves and spendable balances

**User Story:** As a user, I want to see how much XLM is locked and how much I can spend, so that my sends do not fail unexpectedly.

**Owner:** Codex (calculation and UI) and Antigravity (ledger values).

#### Acceptance Criteria

1. THE Owllet_App SHALL compute Minimum_Balance from the live Base_Reserve, Subentry_Count, `num_sponsoring` and `num_sponsored` supplied by the Stellar_Gateway.
2. THE Owllet_App SHALL compute Spendable_XLM including XLM selling Liabilities.
3. THE Owllet_App SHALL display total XLM, reserved XLM and Spendable_XLM as separate values.
4. THE Owllet_App SHALL perform all balance, reserve, fee and amount arithmetic with exact integer stroops or exact decimal strings.
5. THE Owllet_App SHALL reject any amount with more than 7 decimal places without rounding it.
6. IF any computed amount exceeds the signed 64-bit stroop range, THEN THE Owllet_App SHALL reject the amount.
7. WHEN Spendable_XLM is zero, THE Owllet_App SHALL classify Spendability_State as `reserve_only`, display zero spendable XLM and disable outgoing transactions.
8. WHEN a Trustline is created or removed, THE Owllet_App SHALL recompute Minimum_Balance and Spendable_XLM from the refreshed account state.
9. THE Stellar_Gateway SHALL return Base_Reserve and base fee from the latest ledger header with the observed ledger sequence and close time.
10. IF the Base_Reserve or account state is older than its Freshness_Limit, THEN THE Owllet_App SHALL classify Spendability_State as `spendability_unknown` and SHALL refresh before proposing or signing any transaction.
11. THE Owllet_App SHALL include reserves sponsored by external accounts in Minimum_Balance through `num_sponsored`, and SHALL display that some reserves are sponsored by another account.

### Requirement 8: Asset identity and Trustlines

**User Story:** As a user holding USDC, I want the wallet to recognize the real USDC by its issuer, so that I am not fooled by look-alike assets.

**Owner:** Codex (validation, pinning and UI) and Antigravity (approved asset list and issuer data).

#### Acceptance Criteria

1. THE Owllet_App SHALL identify every issued asset by its full Asset_Identity.
2. THE Owllet_App SHALL never treat an asset as USDC based on its asset code alone.
3. THE Stellar_Gateway SHALL publish an approved asset list per Stellar_Network containing asset code, issuer, display name, decimals and logo reference.
4. THE Owllet_App SHALL label an asset as verified only when its Asset_Identity is a Verified_Asset for the active Stellar_Network.
5. IF the Stellar_Gateway's approved list contains a USDC entry whose issuer differs from the Pinned_Issuer, THEN THE Owllet_App SHALL treat that entry as unverified and SHALL report the mismatch through app diagnostics.
6. WHEN the user adds a Trustline, THE Owllet_App SHALL show the asset code, full issuer G_Address, limit, reserve cost and fee before signing.
7. THE Owllet_App SHALL create MVP Trustlines with the maximum protocol limit.
8. IF Spendable_XLM is less than one Base_Reserve plus the fee, THEN THE Owllet_App SHALL block Trustline creation and SHALL state the XLM shortfall.
9. WHILE an issuer requires authorization and the Trustline is not authorized, THE Owllet_App SHALL display the Trustline as pending authorization and SHALL block sends and receives of that asset.
10. WHILE a Trustline is authorized only to maintain liabilities, THE Owllet_App SHALL block new receives of that asset.
11. WHERE an issuer has clawback enabled, THE Owllet_App SHALL disclose that the issuer can claw back the asset.
12. WHEN the user removes a Trustline, THE Owllet_App SHALL require a zero balance and zero Liabilities for that Trustline.
13. IF an incoming amount would exceed Receive_Capacity, THEN THE Owllet_App SHALL report that the Trustline limit prevents receipt.
14. THE Owllet_App SHALL display held assets that are not Verified_Assets as read-only and unverified, showing the full issuer.
15. THE Owllet_App SHALL allow Trustline creation only for Verified_Assets, including when the asset arrives from a QR code, payment request or deep link.

### Requirement 9: Sending XLM and activating destinations

**User Story:** As a sender, I want the wallet to choose the correct operation for the destination, so that my XLM reaches new and existing accounts without silent changes.

**Owner:** Codex.

#### Acceptance Criteria

1. WHEN the XLM destination is a standard G_Address that the Stellar_Gateway reports `not_found` within its Freshness_Limit, THE Owllet_App SHALL propose a CreateAccount operation.
2. WHEN the XLM destination's Base_Account is `found` within its Freshness_Limit, THE Owllet_App SHALL propose a Payment operation.
3. IF the destination lookup result is `unavailable` or stale, THEN THE Owllet_App SHALL block the send until a fresh definitive result is obtained, regardless of any Memo entered.
4. IF a proposed CreateAccount starting balance is below twice a Base_Reserve within its Freshness_Limit, THEN THE Owllet_App SHALL block the send and SHALL state the minimum.
5. IF no Base_Reserve within its Freshness_Limit is available, THEN THE Owllet_App SHALL not propose a CreateAccount operation.
6. WHEN proposing CreateAccount, THE Owllet_App SHALL tell the user that the operation creates a new account and that its reserve stays locked in the recipient account.
7. WHEN the Owllet_App refreshes the destination before signing and the required operation type has changed, THE Owllet_App SHALL show the changed operation and SHALL require new user confirmation.
8. IF the network rejects a CreateAccount because the account already exists, THEN THE Owllet_App SHALL refresh the destination and SHALL require new confirmation for any Payment replacement.
9. THE Owllet_App SHALL never silently change the asset, amount, destination, operation type or Memo of a confirmed Transaction_Intent.
10. IF the destination's Base_Account equals the source G_Address, THEN THE Owllet_App SHALL reject the send.
11. IF the sum of the amount and the fee exceeds Spendable_XLM, THEN THE Owllet_App SHALL block the send and SHALL state the shortfall.

### Requirement 10: Sending issued assets

**User Story:** As a sender of USDC, I want the wallet to check that the recipient can hold USDC, so that my payment does not fail after I pay a fee.

**Owner:** Codex (send flow) and Antigravity (destination preflight).

#### Acceptance Criteria

1. WHEN the user sends an issued asset, THE Owllet_App SHALL use a Payment operation with the full Asset_Identity.
2. THE Owllet_App SHALL allow issued-asset sends only for Verified_Assets, including when the asset arrives from a QR code, payment request or deep link.
3. IF the destination Base_Account is `not_found`, THEN THE Owllet_App SHALL block an issued-asset send and SHALL explain that the recipient account must first be activated with XLM.
4. IF the destination account or Trustline evidence is `unavailable` or older than its Freshness_Limit, THEN THE Owllet_App SHALL block the issued-asset send until fresh evidence is obtained.
5. IF the destination has no Trustline for the Asset_Identity, THEN THE Owllet_App SHALL block the send and SHALL explain that the recipient must add the Trustline.
6. IF the destination Trustline is not authorized, THEN THE Owllet_App SHALL block the send.
7. IF the amount exceeds the destination Receive_Capacity, THEN THE Owllet_App SHALL block the send.
8. IF the amount exceeds the source Spendable_Asset, THEN THE Owllet_App SHALL block the send.
9. IF Spendable_XLM is below the fee, THEN THE Owllet_App SHALL block the issued-asset send and SHALL state the XLM needed for the fee.
10. IF the destination Base_Account equals the asset issuer, THEN THE Owllet_App SHALL block the send in the MVP and SHALL explain that payments to the issuer are not supported.
11. THE Stellar_Gateway SHALL provide a destination preflight result containing the observed ledger, Base_Account existence, Memo_Required_Flag status and Trustline status for a requested Asset_Identity.
12. THE Owllet_App SHALL not offer path payments, DEX offers or cross-asset conversion in the MVP.

### Requirement 11: Memo entry, validation and preservation

**User Story:** As a user sending to an exchange, I want the exact memo I was given carried through to the signed transaction, so that the exchange credits my deposit.

**Owner:** Codex.

#### Acceptance Criteria

1. THE Owllet_App SHALL support the Memo types `none`, `text`, `id`, `hash` and `return` for sends.
2. THE Owllet_App SHALL require the user or the payment source to choose the Memo type explicitly.
3. THE Owllet_App SHALL never infer a Memo type from the content of the entered value.
4. IF a `text` Memo exceeds 28 bytes in UTF-8 encoding, THEN THE Owllet_App SHALL reject it without truncation.
5. THE Owllet_App SHALL measure `text` Memo length in exact UTF-8 bytes of the supplied value, including multi-byte characters and emoji, without Unicode normalization.
6. THE Owllet_App SHALL never trim, normalize or otherwise alter a supplied Memo value.
7. THE Owllet_App SHALL parse an `id` Memo as a decimal unsigned 64-bit integer without floating-point conversion.
8. IF an `id` Memo is empty, contains a sign, whitespace or non-decimal character, or exceeds 18446744073709551615, THEN THE Owllet_App SHALL reject it.
9. THE Owllet_App SHALL accept the `id` Memo value 0 as a valid Memo distinct from `none`.
10. THE Owllet_App SHALL treat a `text` Memo containing digits, such as `00042`, as distinct from the `id` Memo 42.
11. THE Owllet_App SHALL accept `hash` and `return` Memo input only as 64 hexadecimal characters, case-insensitive.
12. IF a `hash` or `return` Memo is not exactly 64 hexadecimal characters, THEN THE Owllet_App SHALL reject it.
13. THE Owllet_App SHALL display an `id` Memo as a decimal number without leading zeros, a `hash` or `return` Memo as 64 lowercase hexadecimal characters, and a `text` Memo verbatim with leading and trailing whitespace made visible.
14. THE Owllet_App SHALL preserve the exact Memo type and value from a QR code, payment request, provider instruction or manual entry through review, confirmation, Signed_Envelope and history.
15. IF two input sources supply different Memo types or values, THEN THE Owllet_App SHALL stop and SHALL require the user to choose one explicitly.
16. THE Owllet_App SHALL inform the user that Memos are publicly visible on the ledger.
17. THE Stellar_Core SHALL encode the Memo in the Signed_Envelope exactly as specified in the Transaction_Intent.
18. IF the Stellar_Core cannot encode a Memo exactly, THEN THE Stellar_Core SHALL fail the signing request.

### Requirement 12: SEP-0029 memo-required enforcement

**User Story:** As a user sending to a pooled exchange account, I want the wallet to stop me from sending without a required memo, so that I do not lose funds.

**Owner:** Codex (enforcement) and Antigravity (data entry lookup).

#### Acceptance Criteria

1. THE Stellar_Gateway SHALL report for a destination G_Address whether its Memo_Required_Flag is `required`, `not_set` or `unavailable`, with the observed ledger.
2. WHEN a destination G_Address has the Memo_Required_Flag and the Memo is `none`, THE Owllet_App SHALL block the Payment.
3. WHEN a destination G_Address has the Memo_Required_Flag and the Memo is an empty `text` Memo, THE Owllet_App SHALL block the Payment.
4. IF the Memo_Required_Flag status is `unavailable` or older than its Freshness_Limit, THEN THE Owllet_App SHALL block the Payment until a fresh status is obtained, regardless of any Memo entered.
5. WHEN the destination is an M_Address, THE Owllet_App SHALL skip the Memo_Required_Flag check for that destination.
6. WHEN the Memo_Required_Flag is `not_set` and the Memo is `none`, THE Owllet_App SHALL warn that exchanges often require a Memo even when the account is not flagged and SHALL require the user's acknowledgement before review.
7. THE Owllet_App SHALL apply the Memo_Required_Flag check to the Payment destination G_Address of every Transaction_Intent.
8. WHEN the destination is refreshed before signing and the Memo_Required_Flag status has changed, THE Owllet_App SHALL re-evaluate criteria 2 to 6 and SHALL require new confirmation.

### Requirement 13: Muxed destinations

**User Story:** As a user sending to a service that uses muxed accounts, I want M-addresses handled correctly, so that the service routes my payment to the right customer.

**Owner:** Codex.

#### Acceptance Criteria

1. THE Stellar_Core SHALL parse an M_Address into its Base_Account and Muxed_ID without precision loss.
2. THE Stellar_Core SHALL encode an M_Address destination in the Signed_Envelope as a `MuxedAccount` carrying the original Muxed_ID.
3. THE Owllet_App SHALL display both the Base_Account and the Muxed_ID on review and confirmation screens.
4. THE Owllet_App SHALL look up account existence and Trustlines using the Base_Account.
5. IF an M_Address destination's Base_Account is `not_found`, THEN THE Owllet_App SHALL reject the send because CreateAccount does not accept a muxed destination.
6. IF an M_Address destination is combined with any Memo other than `none` from any input source, THEN THE Owllet_App SHALL reject the Transaction_Intent.
7. WHEN the Owllet_App rejects an M_Address and Memo combination, THE Owllet_App SHALL explain that this is an Owllet safety policy to prevent two conflicting routing instructions.
8. IF an M_Address fails StrKey checksum or length validation, THEN THE Owllet_App SHALL reject it.
9. THE Owllet_App SHALL preserve the M_Address and Muxed_ID in history.
10. THE Owllet_App SHALL not use an M_Address as a transaction source in the MVP.
11. THE Owllet_App SHALL display a Muxed_ID as a decimal number without leading zeros.

### Requirement 14: Fees

**User Story:** As a user, I want a fair fee shown before I sign, so that my transaction is included without overpaying.

**Owner:** Antigravity (fee data) and Codex (fee selection and display).

#### Acceptance Criteria

1. THE Stellar_Gateway SHALL return fee statistics as integer stroops per operation, with the observed ledger and a staleness indicator.
2. THE Stellar_Gateway SHALL never return a fee below the network minimum base fee.
3. THE Owllet_App SHALL compute the maximum transaction fee as the per-operation fee multiplied by the operation count.
4. THE Owllet_App SHALL display the maximum fee in XLM before confirmation.
5. IF the selected per-operation fee exceeds the fee cap in the Shared_Contract, THEN THE Owllet_App SHALL require explicit confirmation of the higher fee.
6. IF fee statistics are unavailable and a network minimum base fee within its Freshness_Limit is available, THEN THE Owllet_App SHALL use that network minimum base fee only after informing the user that inclusion may be delayed.
7. THE Owllet_App SHALL include the maximum fee in every Spendable_XLM check.
8. THE Owllet_App SHALL set the per-operation fee to at least the network minimum base fee from the latest ledger observation within its Freshness_Limit, and SHALL not substitute a fixed constant for that minimum.
9. IF no network minimum base fee within its Freshness_Limit is available, THEN THE Owllet_App SHALL block signing and SHALL refresh the ledger parameters.

### Requirement 15: Local verification before signing

**User Story:** As a self-custody user, I want my device to check every transaction detail before signing, so that a compromised backend cannot trick me into signing something else.

**Owner:** Codex.

#### Acceptance Criteria

1. THE Stellar_Core SHALL build the transaction XDR from the confirmed Transaction_Intent on the device.
2. THE Stellar_Core SHALL build exactly one operation per Transaction_Intent in the MVP.
3. THE Stellar_Core SHALL leave the operation source account unset so the transaction source applies.
4. WHEN the Stellar_Core signs, THE Stellar_Core SHALL verify that the transaction source equals the G_Address of the opened account handle.
5. WHEN the Stellar_Core signs, THE Stellar_Core SHALL verify the sequence number equals the refreshed account sequence plus one.
6. WHEN the Stellar_Core signs, THE Stellar_Core SHALL verify that the fee does not exceed the confirmed maximum fee.
7. WHEN the Stellar_Core signs, THE Stellar_Core SHALL verify the Network_ID, operation type, destination, Asset_Identity, amount and Memo against the Transaction_Intent.
8. WHEN the Stellar_Core signs a ChangeTrust, THE Stellar_Core SHALL verify the asset code, issuer, limit and add or remove action against the Transaction_Intent, where removal is a limit of zero.
9. WHEN the Stellar_Core signs, THE Stellar_Core SHALL verify that the Validity_Window has a finite `maxTime` no later than the limit in the Shared_Contract.
10. THE Stellar_Core SHALL produce only `ENVELOPE_TYPE_TX` envelopes and SHALL reject `ENVELOPE_TYPE_TX_V0` and fee-bump envelope types.
11. THE Stellar_Core SHALL reject preconditions other than time bounds, including ledger bounds, minimum sequence number, minimum sequence age, minimum sequence ledger gap and extra signers.
12. THE Stellar_Core SHALL reject operation types outside CreateAccount, Payment and ChangeTrust in the MVP.
13. IF any verification fails, THEN THE Stellar_Core SHALL refuse to sign and SHALL return a typed error identifying the mismatched field.
14. IF the account has signers other than the master key or thresholds the master key cannot satisfy, THEN THE Owllet_App SHALL block signing and SHALL explain that the account uses unsupported multi-signature settings.
15. THE Stellar_Core SHALL decode the Signed_Envelope after signing and SHALL confirm it matches the Transaction_Intent before returning it.
16. THE Stellar_Core SHALL return the Transaction_Hash computed from the Signature_Payload together with the Signed_Envelope.
17. THE Stellar_Core SHALL compute the Transaction_Hash as the SHA-256 digest of the XDR-encoded Signature_Payload.
18. THE Stellar_Core SHALL produce the Ed25519 signature over the 32-byte Transaction_Hash and SHALL never sign the Signature_Payload bytes or the envelope bytes directly.
19. THE Stellar_Core SHALL attach each signature as a Decorated_Signature whose hint equals the last 4 bytes of the signing public key.
20. WHEN the Stellar_Core decodes its own Signed_Envelope under criterion 15, THE Stellar_Core SHALL verify the Decorated_Signature over the recomputed Transaction_Hash before returning it.

### Requirement 16: Submission, unknown outcomes and duplicate prevention

**User Story:** As a user, I want sends to be safe across double taps, crashes, timeouts and restarts, so that a payment is never duplicated or falsely reported as failed.

**Owner:** Codex (Source_Lock, journal and reconciliation) and Antigravity (submission and status).

#### Acceptance Criteria

1. THE Owllet_App SHALL acquire the Source_Lock before reading the sequence number for any outgoing transaction, including ChangeTrust.
2. WHEN the user confirms the same Transaction_Intent more than once, THE Owllet_App SHALL reuse its Intent_ID and SHALL create at most one Signed_Envelope.
3. WHEN a Signed_Envelope is ready, THE Owllet_App SHALL atomically persist the exact envelope bytes, expected Transaction_Hash, Intent_ID, Stellar_Network_Key, source, sequence number, Validity_Window and pending state in the Submission_Journal before the first network call for that envelope.
4. IF persisting the Submission_Journal entry fails, THEN THE Owllet_App SHALL discard the Signed_Envelope without submitting it.
5. WHILE a Submission_Journal entry for a source account is pending, in Unknown_Outcome or rejected and is not Envelope_Inert, THE Owllet_App SHALL hold the Source_Lock and SHALL block new transactions from that source account on that Stellar_Network.
6. THE Owllet_App SHALL retry submission only with the identical persisted envelope bytes, a bounded number of times defined in the Shared_Contract.
7. THE Owllet_App SHALL never automatically sign a replacement transaction after a crash, timeout, missing hash, consumed sequence number, provider lag or missing history.
8. IF a submission request times out, returns a transport error or returns a result that is not a Definitive_Rejection, THEN THE Owllet_App SHALL keep the entry in Unknown_Outcome.
9. WHEN the Stellar_Gateway reports a Definitive_Rejection for the expected Transaction_Hash, classified with the entry's Uncertain_Relay history, THE Owllet_App SHALL mark the entry rejected, SHALL keep the Source_Lock while the entry is not Envelope_Inert, and SHALL release the Source_Lock as soon as an observation proves the entry Envelope_Inert.
10. WHEN a ledger observation shows the expected Transaction_Hash succeeded, THE Owllet_App SHALL mark the entry confirmed and SHALL release the Source_Lock.
11. WHEN a ledger observation shows the expected Transaction_Hash was applied and failed, THE Owllet_App SHALL mark the entry failed, SHALL report that the fee was charged and SHALL release the Source_Lock.
12. WHEN a single account observation reports a closed ledger whose close time is later than the entry's `maxTime` together with an account sequence number below the entry's sequence at that ledger, THE Owllet_App SHALL mark the entry expired and SHALL release the Source_Lock.
13. IF the account sequence number has reached the entry's sequence but the expected Transaction_Hash cannot be found, THEN THE Owllet_App SHALL query the account's transaction at that sequence through an alternate lookup.
14. IF the alternate lookup cannot resolve the transaction, THEN THE Owllet_App SHALL place the entry in Unresolved_State, SHALL release the Source_Lock because the entry is Envelope_Inert, and SHALL show guidance that the outcome is not yet known and that no replacement has been sent.
15. IF the alternate lookup finds a different transaction at the entry's sequence, THEN THE Owllet_App SHALL mark the entry superseded, SHALL release the Source_Lock, SHALL show that transaction's details and SHALL never treat the original as failed without that evidence.
16. WHEN the app restarts or unlocks with entries that are pending or in Unknown_Outcome, THE Owllet_App SHALL resume reconciliation before admitting new transactions from the affected source, and SHALL resume background re-checks of entries in Unresolved_State.
17. IF the persisted envelope bytes cannot be read, THEN THE Owllet_App SHALL reconcile that entry using only its Transaction_Hash and sequence number and SHALL not re-sign it.
18. WHILE the Rollout_Policy disables new Stellar activity, THE Owllet_App SHALL continue read-only reconciliation of existing journal entries.
19. THE Owllet_App SHALL prune a compact terminal record only after its retention period in the Shared_Contract has elapsed or, when the terminal archive reaches its bound, oldest first among terminal records.
20. THE Owllet_App SHALL bound the active Submission_Journal in entries and bytes and SHALL fail closed for new transactions when the bound is reached, without evicting any entry that is pending, in Unknown_Outcome, in Unresolved_State or in Needs_Review_State.
21. THE Owllet_App SHALL send the expected Transaction_Hash and Intent_ID with every submission.
22. THE Stellar_Gateway SHALL compute the Transaction_Hash from the Signature_Payload under the route's Network_ID and SHALL reject the submission if it differs from the client's expected Transaction_Hash.
23. THE Stellar_Gateway SHALL relay the Signed_Envelope bytes unchanged.
24. IF the provider reports a Transaction_Hash that differs from the computed Transaction_Hash, THEN THE Stellar_Gateway SHALL report a hash mismatch error.
25. THE Stellar_Gateway SHALL admit at most one in-flight relay per Stellar_Network and Transaction_Hash within its coordination scope through a Submission_Lease, SHALL return stable earlier outcomes for repeated submissions, and SHALL not let a transient or ambiguous outcome block a later relay of the same bytes. The coordination scope is all replicas when a shared store is available and the process otherwise.
26. THE Stellar_Gateway SHALL report transaction status as `pending`, `success`, `failed`, `rejected` or `not_found` with the observed ledger and the provider's Coverage_Bounds, never converting `not_found` to `failed` or `rejected`.
27. WHILE an entry is in Unresolved_State, THE Owllet_App SHALL re-check it automatically with bounded exponential backoff for the escalation period in the Shared_Contract.
28. WHEN the escalation period ends without resolution, THE Owllet_App SHALL move the entry to Needs_Review_State, SHALL show the Transaction_Hash, sequence number, Stellar_Network and a public explorer reference, and SHALL offer an export of those public details for support.
29. WHEN a later observation matches an entry in Unresolved_State or Needs_Review_State to a confirmed, failed or superseding transaction, THE Owllet_App SHALL move the entry to that terminal state.
30. WHEN the user starts a new Transaction_Intent from a source with an entry in Unresolved_State or Needs_Review_State, THE Owllet_App SHALL show the Duplicate_Intent_Warning if the destination, Asset_Identity and amount match, and SHALL require acknowledgement before review.
31. WHERE the user marks a Needs_Review_State entry as reviewed, THE Owllet_App SHALL stop automatic re-checks for it and SHALL keep it in history labeled as an unresolved outcome.
32. IF the Stellar_Gateway is unreachable while an entry is pending or in Unknown_Outcome and is not known to be Envelope_Inert, THEN THE Owllet_App SHALL keep the Source_Lock, SHALL show that it is waiting for the network, and SHALL release the lock as soon as an observation proves the entry Envelope_Inert or terminal.
33. THE Owllet_App SHALL never offer to sign a replacement for an entry in Unknown_Outcome, Unresolved_State or Needs_Review_State.
34. THE Owllet_App SHALL persist an attempt record in the Submission_Journal before each relay, so that a crash after a relay is treated as an Uncertain_Relay.
35. WHILE a rejected entry is not yet Envelope_Inert, THE Owllet_App SHALL keep observing its Transaction_Hash, SHALL correct the entry to confirmed or failed if a later observation shows it applied, and SHALL apply the Duplicate_Intent_Warning to matching new intents.
36. WHEN an entry reaches a terminal state, THE Owllet_App SHALL replace it with a compact terminal record that keeps the Transaction_Hash, sequence number, summary, outcome and terminal time and drops the envelope bytes.
37. IF the deployment is replicated or its topology is not verified, and the shared Submission_Lease store is not configured, not reachable or failed its startup check, THEN THE Stellar_Gateway SHALL refuse new relays with a retryable error before contacting any provider and SHALL keep read-only reconciliation operations available.
38. WHERE the existing Redis connection is configured, THE Stellar_Gateway SHALL reuse that connection for the Submission_Lease only after a startup check confirms the Redis features the lease needs.
39. WHERE the deployment is verified to run one process with shared worker state and no overlapping deploys, THE Stellar_Gateway SHALL coordinate relays within that process and SHALL report the coordination scope in metrics.
40. THE Stellar_Gateway SHALL never switch from shared Submission_Lease coordination to in-process coordination while running.
41. THE Stellar_Gateway SHALL include failed transactions in the alternate lookup and SHALL compare sequence numbers only of transactions whose source account is the requested account, ignoring incoming and other-source transactions.
42. WHEN the alternate lookup finds no transaction at the requested sequence, THE Stellar_Gateway SHALL report whether the scan passed the requested sequence, reached its page limit or reached the oldest available record, and SHALL report the lowest observed sequence of a requested-source transaction, or none when no such transaction was observed, including at the page limit.

### Requirement 17: Transaction history

**User Story:** As a user, I want accurate Stellar history, so that I can confirm what I sent and received.

**Owner:** Antigravity (history data) and Codex (display).

#### Acceptance Criteria

1. THE Stellar_Gateway SHALL return paginated Stellar history for a G_Address with a cursor, Coverage_Bounds and an explicit `truncated` indicator.
2. THE Stellar_Gateway SHALL return for each item the Transaction_Hash, operation index, operation type, ledger, close time, success flag, fee charged, source, destination, Asset_Identity, stroop amount, Memo type and Memo value.
3. THE Stellar_Gateway SHALL return the Muxed_ID for muxed sources or destinations.
4. THE Owllet_App SHALL display Memo values exactly as recorded on the ledger, using the display rules of Requirement 11.
5. THE Owllet_App SHALL merge Submission_Journal entries with history without creating duplicate rows for the same Transaction_Hash and operation index.
6. THE Owllet_App SHALL show failed transactions with the fee charged.
7. THE Owllet_App SHALL label CreateAccount receipts as account activation.
8. THE Owllet_App SHALL key Stellar history by the stable Owllet wallet identity and Stellar_Network_Key.
9. THE Owllet_App SHALL show history for the Display_Window by default and SHALL load older pages through the history cursor on request, within provider coverage.
10. WHILE history is truncated or Coverage_Bounds do not span the Display_Window, THE Owllet_App SHALL state that older history may be missing.
11. THE Owllet_App SHALL not use a truncated history response as evidence that an account was never used.
12. THE Owllet_App SHALL load and display current balances from account state independently of history loading, so that a history failure, truncation or coverage limit never delays, hides or changes current balances.

### Requirement 18: Seed recovery and account discovery

**User Story:** As a user restoring my recovery phrase, I want accounts that I used only on Stellar found automatically, so that I do not lose access to them.

**Owner:** Codex (discovery integration) and Antigravity (current-existence and historical-activity evidence).

#### Acceptance Criteria

1. THE Stellar_Gateway SHALL report current existence of a pubnet G_Address as `found`, `not_found` or `unavailable`.
2. THE Stellar_Gateway SHALL report a Historical_Activity_Result with Coverage_Bounds for a pubnet G_Address, including activity of accounts that were later merged when the configured providers cover it.
3. THE Stellar_Gateway SHALL report `no_activity_proven` only when the Coverage_Bounds start at or before the earliest ledger in which the account could have existed.
4. WHEN the configured providers answer completely within their Coverage_Bounds but a Coverage_Limit prevents full-lifetime coverage, THE Stellar_Gateway SHALL report `no_activity_in_coverage` with those Coverage_Bounds.
5. IF a historical-activity query fails because of a timeout, rate limit, provider error or partial answer, THEN THE Stellar_Gateway SHALL report `unavailable` and SHALL never report `no_activity_in_coverage` or `no_activity_proven` for it.
6. WHEN Seed_Discovery checks an Account_Index and any chain, including Stellar, returns positive evidence, THE Owllet_App SHALL treat the index as used.
7. WHEN Seed_Discovery checks an Account_Index, THE Owllet_App SHALL count the index as unused only if every chain check for that index returned a definitive negative, the Stellar existence result is `not_found`, and the Historical_Activity_Result is `no_activity_proven` or `no_activity_in_coverage`.
8. IF the Stellar existence result or Historical_Activity_Result is `unavailable` and no other chain returned positive evidence, THEN THE Owllet_App SHALL not count the index toward the unused gap, SHALL end the current run of consecutive unused indexes at that index, and SHALL record the index for a Stellar re-check.
9. WHILE Stellar checks are unavailable, THE Owllet_App SHALL continue EVM, Solana, TRON and Bitcoin discovery and SHALL restore accounts those chains prove used.
10. WHERE the Rollout_Policy does not admit Stellar, THE Owllet_App SHALL make no Stellar discovery requests and SHALL run the existing discovery for other chains unchanged.
11. WHEN Stellar becomes admitted for a seed group that was scanned without Stellar, THE Owllet_App SHALL run a Stellar_Catch_Up_Scan for that seed group.
12. THE Owllet_App SHALL apply the existing limits of 20 accounts and a gap of 5 unused accounts to Seed_Discovery and to the Stellar_Catch_Up_Scan.
13. THE Owllet_App SHALL preserve the existing `added` set so a retry within one scan does not restore an account the user removed during that scan.
14. WHILE the vault is locked, THE Owllet_App SHALL pause Stellar discovery and SHALL wipe the seed buffer.
15. IF the wallet is removed or the same phrase is re-imported during discovery, THEN THE Owllet_App SHALL stop the in-flight scan without saving accounts.
16. THE Owllet_App SHALL show the discovery retry state while any index awaits a Stellar re-check.
17. THE Owllet_App SHALL preserve manual account creation and gap filling for Account_Indexes the scan did not add.
18. THE Owllet_App SHALL send only public G_Addresses and the wallet identity to the Stellar_Gateway during discovery.
19. THE Owllet_App SHALL guarantee recovery of Stellar accounts that currently exist on pubnet within the Seed_Discovery limits of criterion 12.
20. THE Owllet_App SHALL treat recovery of merged Stellar accounts as best effort, limited to the Coverage_Bounds of the configured providers.
21. THE Owllet_App SHALL never present a `no_activity_in_coverage` result as proof that an address was never used.
22. WHILE an index awaits a Stellar re-check because of an `unavailable` result, THE Owllet_App SHALL tell the user that the check failed temporarily and will be retried.
23. WHEN a scan completes with any `no_activity_in_coverage` result, THE Owllet_App SHALL tell the user that older Stellar history could not be checked and SHALL offer manual account addition, using text distinct from the temporary-failure message.
24. WHEN the user removes a Seed_Wallet account, THE Owllet_App SHALL persist its Account_Index in the seed group's Discovery_Exclusion set under the same wallet lock and before the account list is updated.
25. THE Owllet_App SHALL keep the Discovery_Exclusion set after the discovery checkpoint is deleted, across restarts, and across Seed_Discovery runs and Stellar_Catch_Up_Scans.
26. THE Owllet_App SHALL never restore an Account_Index in the Discovery_Exclusion set through Seed_Discovery or a Stellar_Catch_Up_Scan.
27. THE Owllet_App SHALL count an excluded Account_Index as used for gap counting without restoring it.
28. WHEN the user explicitly adds an account at an excluded Account_Index, THE Owllet_App SHALL restore that account and SHALL remove the index from the Discovery_Exclusion set.
29. WHEN the last account of a seed group is removed or the app is reset, THE Owllet_App SHALL delete that seed group's Discovery_Exclusion set.
30. WHEN the user re-imports a recovery phrase whose seed group still has accounts, THE Owllet_App SHALL keep that seed group's Discovery_Exclusion set.
31. WHEN Seed_Discovery, a Stellar re-check or a Stellar_Catch_Up_Scan is about to save an account, THE Owllet_App SHALL re-read, under the wallet lock, the seed group's existence, the scan run identifier, the current wallet list, the vault lock state and the latest Discovery_Exclusion set, and SHALL save only if all of them still permit it.
32. THE Owllet_App SHALL not hold the wallet lock during network requests made for discovery.
33. IF a Stellar check and another chain's check for the same index both fail, THEN THE Owllet_App SHALL keep the index pending for both, so that resolving one does not discard the other's unresolved evidence.
34. WHEN discovery finds an already saved account whose Stellar or other per-chain provisioning has not completed, THE Owllet_App SHALL resume that provisioning instead of skipping the account.
35. THE Owllet_App SHALL count only consecutive definitively unused Account_Indexes toward the gap in criterion 12, SHALL treat an already saved Account_Index as ending that run without restoring it again, and SHALL apply this rule to Seed_Discovery and the Stellar_Catch_Up_Scan.

### Requirement 19: Stellar gateway API contracts

**User Story:** As a client developer, I want versioned, bounded and well-defined backend contracts, so that the app and backend can be built in parallel.

**Owner:** Antigravity.

#### Acceptance Criteria

1. THE Stellar_Gateway SHALL expose capabilities, account state, ledger parameters, fees, approved assets, destination preflight, historical activity, history, submission and transaction status operations under a Stellar_Network_Key path.
2. THE Stellar_Gateway SHALL include a schema version in every response.
3. THE Stellar_Gateway SHALL require the existing authenticated wallet session for account state, preflight, historical activity, history and submission requests.
4. THE Stellar_Gateway SHALL reject request bodies with unknown fields.
5. THE Stellar_Gateway SHALL validate every G_Address and M_Address with StrKey checksum and version-byte checks.
6. THE Stellar_Gateway SHALL reject any request containing a seed, mnemonic, S-secret StrKey or field named for secret material.
7. THE Stellar_Gateway SHALL bound request body size, address batch size, Signed_Envelope size and provider response size as stated in the Shared_Contract.
8. THE Stellar_Gateway SHALL return stable machine-readable error codes for invalid input, unauthorized, rate limited, provider unavailable, provider timeout, not found, wrong network signature, hash mismatch and unsupported envelope.
9. WHEN rate limiting rejects a request, THE Stellar_Gateway SHALL return HTTP 429 with a positive Retry-After value.
10. THE Stellar_Gateway SHALL return amounts as decimal strings of integer stroops.
11. THE Stellar_Gateway SHALL not construct, modify or sign user transactions in the MVP.
12. THE Stellar_Gateway SHALL emit metrics with fixed operation and result labels that exclude addresses, Memos and payloads.
13. IF a Signed_Envelope is not of type `ENVELOPE_TYPE_TX`, contains more than one operation, sets an operation source, or carries preconditions other than time bounds, THEN THE Stellar_Gateway SHALL reject it without forwarding it.
14. THE Stellar_Gateway SHALL enumerate in the Shared_Contract which provider results are Definitive_Rejections.
15. THE Stellar_Gateway SHALL include the observed ledger in every account, destination, fee and status response.
16. WHILE the Rollout_Policy disables new Stellar activity and provider configuration is present, THE Stellar_Gateway SHALL keep account state and transaction status operations available for reconciliation.
17. THE Stellar_Gateway SHALL normalize only the validated EVM wallet identity before calling the existing wallet-session check, and SHALL preserve G_Addresses, M_Addresses, envelope bytes and Memo values exactly.
18. WHILE transfers are disabled by the existing runtime policy, THE Stellar_Gateway SHALL refuse submissions without contacting a provider.
19. WHILE the existing maintenance mode is `read_only`, THE Stellar_Gateway SHALL allow the authenticated read-only reconciliation operations listed in the Shared_Contract, including POST account, account sequence, transaction status and sequence lookup, and SHALL refuse submissions.
20. WHILE the existing maintenance mode is `full` and Emergency_Shutdown is not active, THE Stellar_Gateway SHALL allow only the authenticated read-only reconciliation operations the Shared_Contract lists for full maintenance, and SHALL refuse every other Stellar operation.
21. THE Stellar_Gateway SHALL exclude Signed_Envelopes, Memo values, request bodies and secret material from logs, traces, error-reporting events and error responses.
22. IF the gateway cannot assemble a complete account response, THEN THE Stellar_Gateway SHALL return `unavailable` rather than a response with missing balances or Trustlines.
23. THE Owllet_App SHALL never display an unknown balance as zero, an unknown Trustline as absent, or an unknown account as unused.
24. THE Stellar_Gateway SHALL apply per-wallet request limits to Stellar routes in addition to the existing global per-IP limiter, and SHALL return HTTP 429 with a positive Retry-After value when they are exceeded.
25. WHILE Emergency_Shutdown is active, THE Stellar_Gateway SHALL refuse every Stellar operation, including reconciliation, without contacting any provider.
26. THE Stellar_Gateway SHALL assemble `/account` responses from current account and asset state only, without history, activity or sequence-lookup queries.

### Requirement 20: Provider infrastructure

**User Story:** As an operator, I want Stellar providers configured server-side with safe defaults, so that outages and misconfiguration do not leak credentials or corrupt wallet state.

**Owner:** Antigravity.

#### Acceptance Criteria

1. THE Stellar_Gateway SHALL derive Stellar provider endpoints from Existing_Provider_Credentials, in the same way `routes/blockchain/helpers.rs` derives EVM endpoints, and SHALL read any optional endpoint override from server-side environment configuration only.
2. THE Stellar_Gateway SHALL accept only HTTPS provider URLs without embedded user information, query strings or fragments.
3. IF a configured provider URL for a Stellar_Network is invalid, THEN THE Stellar_Gateway SHALL report that network as unavailable in capabilities and SHALL not fall back to a default endpoint.
4. THE Stellar_Gateway SHALL apply a per-request provider timeout and an overall deadline as stated in the Shared_Contract.
5. THE Stellar_Gateway SHALL never return provider URLs or credentials to clients.
6. WHERE multiple providers are configured, THE Stellar_Gateway SHALL use failover only for read operations and SHALL submit each Signed_Envelope through providers without altering it.
7. THE Stellar_Gateway SHALL use mocked or local-loopback providers in automated tests and SHALL not call live networks in CI.
8. THE Stellar_Gateway SHALL report each provider's retention window or Coverage_Bounds so status and history answers can state what they cover.
9. WHEN provider selection begins, THE Delivery_Process SHALL first obtain from Antigravity a read-only provider comparison covering historical completeness, merged-account coverage, indexing delay, retention, rate budgets, cost and outage handling.
10. THE Stellar_Gateway SHALL use only Public_Providers for initial production and SHALL require no new paid infrastructure, no Stellar-specific API key and no separate provider account.
11. WHERE no provider override is configured for a Stellar_Network, THE Stellar_Gateway SHALL use, in order, the endpoints derivable from Existing_Provider_Credentials that support that network and then the built-in public default endpoints listed in the Shared_Contract.
12. THE Stellar_Gateway SHALL support a complete Horizon-only configuration, with a Stellar RPC endpoint as an optional addition.
13. THE Stellar_Gateway SHALL keep its outbound request rate to each Public_Provider within a budget defined in code below that provider's published limit, and SHALL return `unavailable` with a Retry-After value when the budget is exhausted.
14. THE Stellar_Gateway SHALL share cached ledger, fee and asset data across all users so that per-user traffic does not multiply requests to Public_Providers.
15. THE Stellar_Gateway SHALL reuse Shared_Backend_Infrastructure and SHALL not open separate Redis connections, HTTP clients, metric registries or error-reporting clients for Stellar.
16. THE Stellar_Gateway SHALL require no Stellar environment variable for a working production configuration.
17. WHERE an Existing_Provider_Credential can serve an optional secondary Stellar endpoint, such as Ankr Stellar RPC from `ANKR_API_KEY`, THE Stellar_Gateway SHALL use that endpoint only after its startup capability probe succeeds with that credential on the current plan, including a free tier, and SHALL skip it otherwise without requiring new configuration.

### Requirement 21: Localization and accessibility

**User Story:** As a user in any supported language or using assistive technology, I want Stellar screens and errors to be clear, so that I can use Stellar safely.

**Owner:** Codex.

#### Acceptance Criteria

1. THE Owllet_App SHALL define every new Stellar user-facing string in `app_en.arb`.
2. THE Owllet_App SHALL provide every new Stellar string for `ar`, `es`, `fr`, `ha`, `ig`, `yo` and `zh` in the first production build that can show Stellar on pubnet.
3. WHERE the build is a Non_Production_Build, THE Owllet_App SHALL fall back to English for untranslated Stellar strings.
4. THE Owllet_App SHALL render Stellar screens correctly in right-to-left layout for Arabic.
5. THE Owllet_App SHALL keep G_Addresses, M_Addresses, Memo values and amounts in left-to-right isolation inside right-to-left text.
6. THE Owllet_App SHALL provide screen-reader labels for addresses, Activation_State, Spendability_State, reserves, Memo fields, fees and errors.
7. THE Owllet_App SHALL convey errors and warnings with text, not color alone.
8. THE Owllet_App SHALL keep Stellar screens usable at the platform's largest supported text scale.
9. THE Owllet_App SHALL map every Stellar_Gateway error code to a localized message and a recovery action.

### Requirement 22: Rollout gating

**User Story:** As a product owner, I want Stellar disabled by default and admitted in stages, so that problems reach as few users as possible.

**Owner:** Codex (client gating) and Antigravity (policy and capabilities).

#### Acceptance Criteria

1. THE Stellar_Gateway SHALL publish `stellarEnabled`, `stellarTestnetEnabled` and `stellarEmergencyShutdown` in the existing runtime policy, defaulting to false, false and false.
2. THE Owllet_App SHALL admit new Stellar provisioning only when `stellarEnabled` is true, Emergency_Shutdown is not active and the Stellar_Gateway capabilities report the network available at the time of the check.
3. IF the Owllet_App has never obtained Rollout_Policy and capabilities that admit Stellar for a wallet, THEN THE Owllet_App SHALL not provision or display Stellar for that wallet.
4. WHILE the cached Rollout_Policy is older than its Freshness_Limit, THE Owllet_App SHALL block Stellar sends and Trustline changes and SHALL keep address display available for wallets with a Policy_Admission_Record.
5. WHEN Stellar is disabled after use, THE Owllet_App SHALL preserve Stellar custody, Policy_Admission_Records and Submission_Journal entries.
6. WHILE Stellar is disabled, THE Owllet_App SHALL hide Stellar send, Trustline and receive actions and SHALL continue read-only reconciliation under Requirement 16.
7. THE Delivery_Process SHALL ship Stellar Rust changes in a full native binary release and SHALL not rely on a Shorebird patch.
8. THE Owllet_App SHALL gate Stellar with the Rollout_Policy only, without percentage stages and without a Stellar-specific build audience.
9. THE Stellar_Gateway SHALL not add Stellar entries to existing network catalog, token or runtime responses that builds without Stellar support decode.
10. THE Owllet_App SHALL store a Stellar active-network selection separately from the existing active network key, so that a build without Stellar support never reads a Stellar_Network_Key as its active network.
11. WHILE Emergency_Shutdown is active, THE Owllet_App SHALL hide Stellar actions, SHALL stop automatic Stellar requests including reconciliation, and SHALL keep custody, Policy_Admission_Records and Submission_Journal entries unchanged.
12. WHEN Emergency_Shutdown ends, THE Owllet_App SHALL resume reconciliation before admitting new Stellar transactions.

### Requirement 23: Sponsorship and fee-bump phase (excluded from MVP)

**User Story:** As a product owner, I want sponsored activation evaluated separately, so that Owllet does not commit capital or abuse exposure without an explicit decision.

**Owner:** Kiro (evaluation), with Codex and Antigravity for any later implementation.

#### Acceptance Criteria

1. THE Owllet_App SHALL not initiate, request or sign Sponsored_Reserves or Fee_Bump transactions in the MVP.
2. THE Owllet_App SHALL recognize and display balances, reserves and incoming activity that result from sponsorship by external accounts.
3. THE Stellar_Gateway SHALL operate no sponsoring account and no fee account in the MVP.
4. WHERE a later phase adds sponsorship, THE Delivery_Process SHALL require product-owner approval of a budget, per-user quota, abuse controls, consent copy and revocation policy before implementation.
5. WHERE a later phase adds sponsorship, THE Owllet_App SHALL show the user which entries are sponsored and that the sponsor can revoke or transfer sponsorship as permitted by the protocol.
6. WHERE a later phase adds Fee_Bump, THE Owllet_App SHALL verify the inner transaction locally before signing and SHALL not let the fee account alter it.
7. WHERE a later phase permits payments to an asset issuer, THE Owllet_App SHALL treat them as an explicit exception that requires a burn warning and separate confirmation.

### Requirement 24: Scope boundaries

**User Story:** As a team member, I want explicit MVP boundaries, so that unrelated Stellar features do not delay or destabilize the release.

**Owner:** All.

#### Acceptance Criteria

1. THE Owllet_App SHALL exclude Stellar swaps, bridges, path payments and DEX offers from the MVP.
2. THE Owllet_App SHALL exclude Stellar cash-in and cash-out from the MVP.
3. THE Owllet_App SHALL exclude Soroban contract calls, contract accounts and C-addresses from the MVP.
4. THE Owllet_App SHALL exclude Stellar WalletConnect, SEP-0043 dApp connectivity and SEP-0010 web authentication from the MVP.
5. THE Owllet_App SHALL exclude S-secret import, AccountMerge sends, signer management, claimable-balance claims and payments to asset issuers from the MVP.
6. THE Stellar_Gateway SHALL leave the existing Merchant_Stellar_Key merchant, Centiiv and NEAR Intents paths unchanged by the wallet MVP.

### Requirement 25: Parallel delivery and ownership

**User Story:** As a delivery lead, I want clear contract agreement, file ownership and isolated worktrees, so that Codex and Antigravity can work in parallel without conflicts.

**Owner:** All.

#### Acceptance Criteria

1. THE Delivery_Process SHALL agree the Shared_Contract v1 schemas, error codes, Definitive_Rejection list, bounds, Freshness_Limits, retry limits and journal retention period before parallel implementation starts.
2. THE Delivery_Process SHALL store the authoritative Shared_Contract in a version-controlled location in the `backend/` repository, as proposed in design.md.
3. THE Delivery_Process SHALL store a version-controlled copy of this spec in the `fomowl_wallet/` repository because the parent workspace is not a Git repository.
4. THE Delivery_Process SHALL assign each changed file exactly one writing owner.
5. THE Delivery_Process SHALL use isolated per-repository worktrees and branches for `owllet-core`, `fomowl_wallet/` and `backend/`.
6. THE Delivery_Process SHALL change a Shared_Contract only through a versioned revision accepted by both Codex and Antigravity.
7. THE Delivery_Process SHALL define rollback conditions for each repository before merge.
8. THE Delivery_Process SHALL merge the backend Shared_Contract implementation before the mobile release that depends on it.
9. THE Delivery_Process SHALL release `owllet-core` Stellar support as a new tagged version before the adapter pins it.
10. THE Delivery_Process SHALL give each new handwritten production module one cohesive responsibility across the Flutter, Rust shared-core and backend repositories.
11. WHEN a new handwritten production file exceeds 300 lines, THE Delivery_Process SHALL require a cohesion review that either splits the file by responsibility or records the justification in the design's exception register.
12. THE Delivery_Process SHALL exclude generated code, fixtures, translations and pre-existing file length from the 300-line review trigger.
13. THE Delivery_Process SHALL keep presentation, business rules, persistence, networking, serialization and cryptographic operations in separate modules.
14. THE Delivery_Process SHALL limit changes to existing large services, handlers and route files to registration, dispatch or delegation into Stellar modules.
15. THE Delivery_Process SHALL not introduce catch-all service, helper or utility files, and SHALL not split cohesive code only to meet a line count.

### Requirement 26: Independent validation and mainnet readiness

**User Story:** As the validation lead, I want independent fixtures and explicit stage gates, so that Stellar signing is proven correct before real funds are at risk.

**Owner:** Kiro (fixtures and plan), with Codex and Antigravity executing their gates.

#### Acceptance Criteria

1. THE Validation_Suite SHALL provide public-mnemonic derivation fixtures from SEP-0005 and a recorded MetaMask cross-check.
2. THE Validation_Suite SHALL provide Signed_Envelope and Transaction_Hash fixtures for CreateAccount, XLM Payment, USDC Payment, ChangeTrust add, ChangeTrust remove and muxed Payment under the testnet Network_Passphrase.
3. THE Validation_Suite SHALL verify every envelope, Transaction_Hash, StrKey and Memo fixture against a second, independent Stellar implementation and SHALL record its name and version.
4. THE Validation_Suite SHALL provide Memo fixtures for 28-byte and 29-byte UTF-8 text, multi-byte characters, untrimmed whitespace, empty text, `text` 00042 versus `id` 42, `id` values 0, 18446744073709551615 and 18446744073709551616, and 63-, 64- and 65-character hash and return values.
5. THE Validation_Suite SHALL provide reserve fixtures for XLM-only activation, zero Spendable_XLM, a reserve-only account receiving XLM, Trustline add and remove, sponsored and sponsoring counts and Liabilities.
6. THE Validation_Suite SHALL provide contract fixtures for `found`, `not_found`, `unavailable`, rate-limited, malformed and stale gateway responses.
7. THE Validation_Suite SHALL provide discovery fixtures for a merged account older than the Display_Window, `no_activity_in_coverage` versus `unavailable` results, a timeout followed by a successful retry, another chain returning positive evidence during a Stellar outage, a disabled rollout, a Stellar_Catch_Up_Scan, and a removed account that stays excluded after the checkpoint is deleted and is restored only by explicit manual addition.
8. THE Validation_Suite SHALL provide submission fixtures for a double tap, concurrent sends from one source, a crash before relay, a crash after relay, a late success after a timeout, a different transaction consuming the sequence number, a superseded entry releasing the Source_Lock, an Unresolved_State entry escalating to Needs_Review_State, a Duplicate_Intent_Warning, an unreadable journal entry and reconciliation during a rollout pause.
9. THE Validation_Suite SHALL provide network fixtures for a wrong-network signature, a hash computed from the envelope instead of the Signature_Payload, a signature computed over the raw Signature_Payload instead of the Transaction_Hash, a wrong Decorated_Signature hint, an altered Trustline limit, an extra operation, an operation source override and unsupported envelope types and preconditions.
10. THE Validation_Suite SHALL provide asset fixtures for counterfeit USDC with the correct code and a different issuer, a gateway list that disagrees with the Pinned_Issuer, unauthorized and full Trustlines, and issuer destinations given as a G_Address and as an M_Address.
11. THE Validation_Suite SHALL provide memo and preflight fixtures for QR and manual Memo conflicts, an M_Address with a Memo from each input source, a Memo_Required_Flag that changes before signing and a send blocked after a failed refresh.
12. THE Validation_Suite SHALL provide compatibility fixtures for a downgrade and re-upgrade, a Legacy_EVM_Key, an unknown explicit family, a lock during provisioning, an offline launch with and without a Policy_Admission_Record, and stale policy.
13. THE Validation_Suite SHALL use only public fixtures and testnet for planned live validation.
14. THE Delivery_Process SHALL require product-owner approval of these requirements before design.md is drafted, and agreement of the Shared_Contract before parallel implementation.
15. THE Delivery_Process SHALL require the fixtures in criteria 1 to 12 to pass against the implementation, and an independent signing review of the Stellar_Core, before testnet enablement.
16. THE Delivery_Process SHALL require recorded testnet evidence for activation, Trustline add and remove, XLM and USDC sends, every Memo type, muxed sends, Unknown_Outcome and Unresolved_State reconciliation, restart, lock and wallet removal before mainnet.
17. THE Delivery_Process SHALL require independent sign-off of the Pinned_Issuer values before mainnet.
18. THE Delivery_Process SHALL require explicit written mainnet readiness approval from the product owner before pubnet enablement.
19. THE Validation_Suite SHALL provide discovery regression fixtures for EVM, Solana, TRON and Bitcoin showing that Discovery_Exclusion and the discovery save guard prevent restoring removed accounts and do not change the result for accounts that were never removed.
20. THE Validation_Suite SHALL provide maintenance fixtures showing that read-only reconciliation operations succeed in `read_only` and `full` maintenance and that Emergency_Shutdown blocks every Stellar operation.
21. THE Validation_Suite SHALL provide Horizon-only fixtures covering account state, sequence observation, destination preflight, fees, submission, status, history and sequence lookup without a Stellar RPC endpoint.

## Open Product Decisions

Status values: **Adopted** means the review's recommendation is now reflected in the acceptance criteria. **Open** means the product owner or a commercial decision is still required.

| ID | Decision | Status | Resolution or remaining question |
| --- | --- | --- | --- |
| D1 | Stellar_Network_Key values | Adopted | `stellar:pubnet` and `stellar:testnet` for wallet routes. Merchant_Stellar_Key stays on existing paths, with any alias at one compatibility boundary (R1.12, R24.6) |
| D2 | Verified_Asset list for MVP | Adopted | XLM and Circle USDC only, with Pinned_Issuers (R8). Independent sign-off of issuer values remains open under B7 |
| D3 | Display of held unverified assets | Adopted | Read-only and labeled unverified (R8.14) |
| D4 | Hash and return Memo input format | Adopted | 64 hexadecimal characters, case-insensitive input, lowercase display (R11.11–11.13) |
| D5 | Memo with an M_Address destination | Adopted | Reject from every input source and explain as Owllet policy (R13.6, R13.7) |
| D6 | Unflagged destination with no Memo | Adopted | Warning plus acknowledgement (R12.6). A memo-required exchange directory remains a later option |
| D7 | Transaction construction location | Adopted | Device builds XDR in Stellar_Core (R15.1) |
| D8 | Providers, history depth and Display_Window | Decided (product owner, corrected) | Reuse Existing_Provider_Credentials (`ALCHEMY_API_KEY` for Stellar RPC, `ANKR_API_KEY` for Horizon) where their current plans include Stellar, then free tiers and public endpoints. No dedicated Stellar API keys, separate provider accounts, new paid infrastructure or required Stellar environment variables (R20.1, R20.10–20.16). 90-day default display with cursor pagination (R17.9). Paid or self-hosted providers can be added later behind the provider trait |
| D9 | Accounts with extra signers or raised thresholds | Adopted | Block signing, keep read-only balance (R15.14) |
| D10 | Rollout controls | Decided (product owner, simplification) | Follow Solana and TRON's operational simplicity: three runtime fields (`stellarEnabled`, `stellarTestnetEnabled`, `stellarEmergencyShutdown`), no percentage stages, no Stellar-specific build audience (R22.1, R22.2, R22.8). Testnet appears only in Non_Production_Builds (R1.5). The pubnet enable date remains a product-owner action after mainnet approval (R26.18) |
| D11 | Translations | Adopted (deadline); Open (vendor) | All eight supported languages (`en`, `ar`, `es`, `fr`, `ha`, `ig`, `yo`, `zh`) in the first production build that can show Stellar on pubnet; English fallback in Non_Production_Builds (R21.1–21.3). The earlier `beta` deadline no longer exists because stages were removed. Translation vendor or reviewer is a product-owner choice |
| D12 | Claimable balances | Adopted (MVP exclusion) | Excluded from MVP (R24.5). Revisit after launch because some exchanges send USDC as claimable balances |
| D13 | Sponsorship and fee-bump phase | Adopted (MVP); Deferred (later phase) | Sender-funded activation for MVP (R23.1). Sponsorship is deferred; any budget, quota or subsidy is a later commercial decision (R23.4) |
| D14 | Stellar for Imported_Wallets | Adopted | Not offered (R4.7) |
| D15 | Stellar contribution to the "wallet used" check | Adopted | Pubnet only, because testnet resets periodically (R18.1, R18.2) |
| D16 | Recovery guarantee when full-lifetime coverage cannot be proven | Adopted | MVP guarantees recovery of currently existing pubnet accounts within the discovery limits (R18.19). Merged-account recovery is best effort within provider coverage (R18.20). `no_activity_in_coverage` counts toward the gap but is never shown as proof of non-use (R18.7, R18.21), and temporary failures are retried and worded differently (R18.8, R18.22, R18.23). Revisit when a provider with full historical coverage is confirmed |
| D17 | Discovery_Exclusion lifetime and scope | Decided (product owner) | Applies across all chains with regression tests (R18.24–18.34, R26.19). Kept while the seed group has accounts, including across phrase re-import; deleted when the last account of the group is removed or on reset; explicit manual addition restores an excluded index |
| D18 | Account responses when a full read is impossible | Decided (product owner) | Complete or `unavailable` (R19.22), with stale last-known values shown on the device and never zeros (R19.23) |
| D19 | Reconciliation during maintenance | Decided (product owner) | Authenticated read-only reconciliation is allowed during `read_only` and `full` maintenance (R19.19, R19.20). Emergency_Shutdown overrides it and blocks every Stellar operation (R19.25, R22.11) |
| D20 | Redis and shared infrastructure | Decided (product owner, corrected) | Reuse the existing `REDIS_URL` connection and other Shared_Backend_Infrastructure; no separate Redis or Stellar-specific infrastructure (R20.15). The Submission_Lease uses the existing connection after a startup compatibility check (R16.38). It runs in process only for a verified single-process deployment (R16.39); otherwise an unavailable Redis makes the gateway refuse new relays while reconciliation continues (R16.37, R16.40, Revision 7). Funds safety does not depend on Redis because only byte-identical verified envelopes are relayed |

### Activation option comparison (input to D13)

| Aspect | Sender-funded activation (MVP) | Sponsored account and Trustline | Fee-bump transactions |
| --- | --- | --- | --- |
| Who pays | External sender pays the starting balance; user pays later fees | Owllet's sponsoring account locks 1 XLM per sponsored account plus 0.5 XLM per sponsored Trustline at today's Base_Reserve | Owllet's fee account pays each transaction fee |
| Nature of cost | None for Owllet | Locked capital, recoverable only when entries are removed or sponsorship is revoked or transferred | Spent fees, not recoverable |
| Consent | None beyond the sender's action | User co-signs the sponsorship transaction | User signs the inner transaction; Owllet signs the outer envelope |
| Abuse exposure | None for Owllet | Sybil account creation ties up capital; needs per-user quotas, KYC or device limits and a budget ceiling | Fee draining through spam; needs rate limits and per-user budgets |
| Revocation constraints | Not applicable | Revoking an account sponsorship requires the account to cover its own reserve; otherwise revocation fails | Not applicable; the next transaction can drop the fee bump |
| Infrastructure | None | Funded hot sponsoring account, key management, monitoring | Funded hot fee account, key management, monitoring |

Owllet is not assumed to subsidize users. Any sponsorship requires decision D13 and the approvals in Requirement 23.

## Technical Blockers

| ID | Blocker | Impact | Owner |
| --- | --- | --- | --- |
| B1 | `owllet-core` has no Stellar support. `AccountFamily` is an exhaustive enum with `Evm`, `Solana` and `Tron` only, and `vault.rs` recognizes only those families. StrKey, XDR encoding, Signature_Payload hashing and a Stellar session or vault must be added. Extending `AccountFamily` changes the public API; a separate `stellar_session` and `stellar_vault` module, following the Bitcoin precedent, avoids that. | All signing requirements | Codex |
| B2 | The pinned core revision `9918187…` has no release tag (`SDK_DEPENDENCY.md`). Stellar work needs an agreed base branch and a new tagged core version. **Planning resolved (task 2.5):** branch `feat/stellar-core` based on `9918187371812e059bb4a6a07b8550c33318f43c`, recorded in local commit `b0406c1935f180138491d69289d8ee58907e65d9`; version 0.3.0 is planned, not tagged. The release tag remains open. | R25.9 | Codex |
| B3 | Mobile `ChainFamilyCodec.fromWireValue`, `NetworkKey.familyOf`, `WalletAccount._parseAddressesByFamily` and the stored enabled-family list map unknown families to EVM, and existing callers depend on that default for Legacy_EVM_Keys. Rejecting unknown explicit families (R1.7) must not break Legacy_EVM_Keys (R1.11), and Stellar data must stay out of the legacy maps (R4.8) so older builds never misread it. | R1.6, R1.7, R1.11, R4.8, R4.12 | Codex |
| B4 | Backend `NetworkFamily` has no Stellar variant, and Merchant_Stellar_Key is already used by merchant and cash-in code. The wallet routes need the D1 keys and one compatibility boundary that leaves those paths unchanged. | R1.12, R19, R24.6 | Antigravity |
| B5 | History and discovery evidence. Horizon is nearing end of life. Stellar RPC keeps a bounded window (stock default about 7 days) and lacks account-scoped payment history. Proving `no_activity_proven` over a full account lifetime, including merged accounts, needs a full-history source such as Horizon with full history, an indexer, Hubble or a Portfolio API. Under D8 the initial production providers are public. SDF's public mainnet Horizon kept one year of history from August 2024 (Antigravity investigation §D), so merged-account recovery covers at most that window. Under D16 this does not block the MVP: current-account recovery is guaranteed and merged-account recovery is best effort. It still blocks any stronger recovery guarantee. | R17, R18.2–18.5, R18.20 | Antigravity, then product owner |
| B6 | Rust Stellar dependencies need a license, supply-chain and binary-size review, a version pin, and a plan for protocol upgrades, under the core's `publish = false` proprietary policy. `stellar-xdr` 30.0.0 has no `curr` feature, requires Rust 1.87, and its `alloc` feature pulls `stellar-strkey`, `hex`, `escape-bytes` and `ethnum` (crates.io metadata, 2026-12-26). **Reviewed (task 2.1, `owllet-core` `docs/stellar-dependency-review.md` at `b0406c1`):** Option A, `stellar-xdr = "=30.0.0"` with `default-features = false, features = ["std"]`; isolated Android arm64 codec delta 178.4 KiB; permissive licenses; zero advisories in the isolated lockfile. Still open: integrated APK size, notice inventory, the actual release toolchain, and RUSTSEC-2026-0620 (`curve25519-dalek` 4.1.3, AVX-512) scope before the signing review. | R15 | Codex |
| B7 | Circle USDC issuers were recorded from Circle's published table on 2026-12-26 (pubnet `GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN`, testnet `GBBD47IF6LWK7P7MDEVSCWR7DPUWV3NY3DTQEVFL4NAT4AQH3ZLLFLA5`). Independent sign-off is still pending. | R8, R26.10, R26.17 | Kiro and product owner |
| B8 | Physical-device validation was paused for Bitcoin (`docs/bitcoin-validation.md`). Stellar testnet evidence (R26.16) needs an approved device and test schedule. Testnet resets can also remove test accounts mid-validation. | R26 | All |
| B9 | No independent signing reviewer has been named (R26.15). | Testnet enablement | Product owner |
| B10 | The backend global rate limiter is per IP (`docs/rate-limiting-2026-11-13.md`). Stellar polling for activation, balances, reconciliation and discovery adds automatic request load. The client needs request budgets and deduplication. | R16, R18, R19.9 | Codex and Antigravity |
| B11 | The parent workspace is not a Git repository, so this spec is untracked until it is copied into a repository (R25.3). | Traceability | Kiro |
| B12 | The Submission_Journal must hold replayable signed envelope bytes in protected storage. A signed envelope is spendable by anyone who obtains it until `maxTime`, so platform storage limits, encryption at rest and the atomic write path must be confirmed for both Android and iOS. | R16.3, R16.17, R16.20 | Codex |
| B13 | The gateway's network-bound signature check and envelope validation (R1.9, R16.22, R19.13) need XDR decoding in `backend/`. The proposed entry is `stellar-xdr = "30.0.0"` with `default-features = false, features = ["std", "base64"]`, to be verified against the backend's Rust 1.100.1 toolchain. If the core also uses `stellar-xdr`, the gateway check is not independent codec validation; Kiro's non-Rust fixtures provide that (R26.3). **Reviewed (task 2.2, `backend/docs/stellar/dependency-review.md`):** `=30.0.0` compiles and passes scratch tests on Rust 1.100.1, adds 7 runtime crates and 1 build crate with permissive licenses, and has no advisories of its own; RUSTSEC-2026-0620 comes from the already locked `curve25519-dalek` 4.1.3. The report is not yet committed. | R1.9, R16.22, R19.13 | Antigravity |
| B14 | Neither Horizon nor Stellar RPC filters transactions by source sequence (Antigravity investigation §H.4). The MVP lookup scans up to five pages (1,000 transactions) of Horizon account history. An exhausted scan stays in Unresolved_State and then Needs_Review_State. These entries release the Source_Lock (R16.14), so the impact is unresolved reporting, not blocked sends. | R16.13–16.15, R16.27–16.31 | Antigravity |
| B15 | The existing backend routes `/{networkKey}/capabilities`, `/fees`, `/account-state` and `/account-history` in `networks.rs` call Bitcoin handlers directly for every network key. Stellar routes need separate paths or family dispatch so that neither Bitcoin nor Stellar requests reach the wrong handler. | R19.1 | Antigravity |
| B17 | `owllet-core/src/accounts/derivation/mod.rs` gates SLIP-10 and its re-export on `feature = "solana"`, so Stellar cannot use SLIP-10 without enabling Solana. A shared feature gate is needed, and Solana derivation output must stay identical. | R2.1 | Codex |
| B18 | Existing middleware rejections (global rate limiter 429, maintenance and feature 503) return legacy bodies, not `stellar.wallet.v1`. The client must map both shapes by HTTP status and Retry-After. | R19.9, R21.9 | Codex and Antigravity |
| B19 | Redis compatibility is unverified. `REDIS_URL` is optional in `backend/.env.example` (with an Upstash TLS example), connections use `server_support::build_redis_connection_manager`, and `routes/referrals.rs` already runs a Lua script with `redis::Script`. The production Redis service, its support for the lease script and keyed expiry, its latency, its command quota, the number of backend replicas and whether deploys overlap must be confirmed before the Submission_Lease uses it (R16.38). **Status (task 2.4 report, 2026-12-26): unverified.** The repository code is confirmed (`redis` 0.32.7, `ConnectionManager`, `redis::Script` precedent, multi-instance heartbeat table), but no production evidence exists. Until it does, the topology counts as unknown and an unavailable shared store makes the gateway refuse new relays (R16.37); the in-process lease is not used (R16.39). **Live gate:** must be verified for a deployment before `/submit` relays through it (testnet staging or pubnet). It does not block offline implementation against fixtures. | R16.25, R16.37–16.40 | Antigravity |
| B20 | SDF operates no public mainnet Stellar RPC endpoint (Antigravity investigation §D), and Stellar RPC cannot enumerate an account's trustlines. Under corrected D8, pubnet uses Stellar RPC through the existing Alchemy key (`stellar-mainnet.g.alchemy.com/v2/{key}`, per Alchemy's Stellar API documentation) and Horizon through the existing Ankr key (`rpc.ankr.com/http/stellar_horizon`, per Ankr's Stellar documentation), falling back to SDF's public Horizon. SDF's public Horizon is rate-limited per IP, has no service-level agreement, is in maintenance mode and keeps one year of history. All Owllet users share the backend's egress address, so the gateway budget and caches (R20.13, R20.14) determine capacity. | R8.14, R19, R20 | Antigravity; operational risk accepted under D8 |
| B24 | It is unverified whether Owllet's current Alchemy and Ankr plans include Stellar access, how Ankr attaches the key to its Horizon endpoint, the per-plan rate limits and compute-unit costs for Stellar calls, and the retention of each provider's Horizon or RPC history. If either plan lacks Stellar, the gateway uses the next endpoint in R20.11 without new configuration. **Status (task 2.3 report, 2026-12-26): unverified for Owllet's credentials.** Documented URLs and free-tier terms are confirmed, and unauthenticated public Ankr endpoints responded, but public responses do not prove authenticated plan access, key-in-path behavior on Horizon subpaths, credit weights or shared quota headroom. Measured retention: Ankr public Horizon about 90 days, SDF public Horizon about 365 days. Revision 9 adds the optional Ankr Stellar RPC candidate (R20.17), whose keyed path and plan access are also unverified. **Live gate:** must be verified, or each unverified candidate recorded as skipped with its fallback accepted by the product owner, before pubnet enablement. It does not block offline implementation against fixtures. | R20.1, R20.10, R20.11, R20.17 | Antigravity |
| B22 | The Horizon-only configuration must be verified for four capabilities: asynchronous submission (`POST /transactions_async`), status by hash, a coherent sequence observation (a latest-ingested-ledger marker returned with the account read, or an equivalent ordered read), and data-entry and trustline fields in the account response. **Status (task 2.3 report, 2026-12-26):** on public SDF and Ankr Horizon, the account response (200 and 404) carries `Latest-Ledger`, exact `GET /ledgers/{L}` lookups work, and the account, trustline, data and flag fields are present, so the coherent-observation rule is defined (`Latest-Ledger: L`, `last_modified_ledger <= L`, close time from `GET /ledgers/{L}`). Asynchronous submission remains unverified: `GET /transactions_async` returning 405 shows only that the route exists, not a successful relay. **Live gate:** a successful testnet relay with captured response shapes is required before testnet relay through the gateway, and the pubnet providers' capabilities must pass the startup probe before pubnet enablement. It does not block offline implementation against fixtures. | R16.6, R16.12, R16.26, R20.12 | Antigravity |
| B23 | SDF's public Horizon is approaching end of life. A replacement Public_Provider or a later self-hosted option must be identified before it is retired. | R20.10 | Antigravity and product owner |
| B21 | Durability of the journal and terminal archive in Android and iOS secure storage at the design's bounds is unverified. | R16.3, R16.20, R16.36 | Codex |
| B16 | Persistent Discovery_Exclusion changes existing discovery behavior for all chains, not only Stellar (approved under D17). Today removed indexes are tracked only in the checkpoint's `added` list, which is deleted when a scan completes (`writeSeedDiscoveryLocked(seedGroupId, null)`), so a new scan of the same seed group starts with an empty list. The change needs regression tests for EVM, Solana, TRON and Bitcoin discovery (R26.19). | R18.24–18.34, R26.19 | Codex |

## Revision History

### Revision 2 (2026-12-26): response to Codex review

| Review finding | Requirements changed |
| --- | --- |
| 1. Separate history from discovery | R17.1, R17.4, R17.9–17.11 (new); R18 rewritten (18.1–18.18); R20.8, R20.9 (new); D8 reopened; D16 added; B5 rewritten |
| 2. Prevent duplicate payments across restarts | R4.9 narrowed, R4.13 (new); R16 rewritten (16.1–16.26); R19.14, R19.16 (new); R22.5, R22.6 extended; B12, B14 added |
| 3. Make network and intent checks executable | R1.9, R1.10 replaced; R15.2, 15.3, 15.8, 15.10, 15.11, 15.16 (new); R16.22–16.26; R19.8 extended, R19.13, R19.15 (new); B13 added |
| 4. Resolve asset and receive conflicts | R6.4–6.6 rewritten, R6.9 (new); R8.5, 8.7, 8.15 (new), R8.6 extended, R8.14 reworded; R10.2, 10.4 (new), R10.10 changed from warning to block, R10.11 extended; R23.7 (new); R24.5 extended; B7 updated |
| 5. Close memo and preflight gaps | R9.1–9.5 require fresh evidence; R11.5, 11.6, 11.9–11.13, 11.15 (new or reworded); R12.3, 12.4, 12.6, 12.8 (new or reworded); R13.6, 13.7, 13.11 (new or reworded) |
| 6. Separate offline display from rollout and storage | R1.6, 1.7 reworded, R1.11, 1.12 (new); R2.7 conditioned on Policy_Admission_Record, R2.11 (new); R4.1, 4.6, 4.8 reworded, R4.11, 4.12 (new); R5.6 replaced, R5.8, 5.9 split; R7.7, 7.10 reworded, R7.11 (new); R22.2–22.4, 22.8 (new or reworded) |
| Decisions D9–D15 and validation | R21.2, 21.3 aligned with pre-beta translation deadline; R23.1, 23.2 separate recognizing external sponsorship from initiating it; R26 extended with criteria 3, 7–12, 14–17 and stage gates |

Glossary additions: Base_Account, Network_ID, Merchant_Stellar_Key, Legacy_EVM_Key, Signature_Payload, Transaction_Hash, Freshness_Limit, Pinned_Issuer, Spendability_State, Intent_ID, Source_Lock, Definitive_Rejection, Unresolved_State, Coverage_Bounds, Historical_Activity_Result, Display_Window, Stellar_Catch_Up_Scan, Policy_Admission_Record. Activation_State no longer includes `active_insufficient_spendable`; that condition is now Spendability_State `reserve_only`.

### Revision 3 (2026-12-26): approval clarifications

| Clarification | Requirements changed |
| --- | --- |
| 1. Stellar signing semantics | Glossary: Signature_Payload and Transaction_Hash separated, Decorated_Signature added. R1.1, R1.9, R1.10 reworded; R15.17–15.20 (new); R26.9 extended |
| 2. Unresolved transaction recovery | Glossary: Envelope_Inert, Needs_Review_State, Duplicate_Intent_Warning. R16.5 narrowed to non-inert entries; R16.12 simplified; R16.14, 16.15 release the Source_Lock; R16.16 reworded; R16.27–16.33 (new); R26.8 extended; B14 updated |
| 3. Persistent discovery exclusions | Glossary: Discovery_Exclusion. R18.13 narrowed to within-scan retries; R18.24–18.30 (new); D17 added; B16 added; R26.7 extended |
| 4. Recovery guarantee and D16 | Glossary: Coverage_Limit, Historical_Activity_Result values `no_activity_in_coverage` and `unavailable` replace `incomplete`. R18.2–18.8 reworded; R18.19–18.23 (new) replace the old R18.18; B5 updated |
| 5. Product decisions | D8, D10, D11, D13 and D16 updated; R17.9 adds pagination |
| Rollout compatibility found during design research | R22.9, R22.10 (new); B15 added |

R18 criteria from Revision 2 were renumbered: old 18.5–18.17 are now 18.6–18.18, and old 18.18 is replaced by 18.19–18.23.

### Revision 4 (2026-12-26): design review and backend investigation

These changes came from `fomowl_wallet/docs/stellar/design-review.md` (Codex) and `backend/docs/stellar/backend-investigation.md` including Addendum 1 (Antigravity), and from the product owner's modularity rule.

| Source | Requirements changed |
| --- | --- |
| Finality and journal (review 3) | Glossary: Definitive_Rejection qualified, Uncertain_Relay added. R16.9 classifies with relay history; R16.12 requires one coherent observation; R16.19, R16.20 compact terminal records and no eviction of unresolved entries; R16.34–16.36 (new) |
| Submission retries and replicas (review 2) | Glossary: Submission_Lease. R16.25 rewritten; R16.37 (new) |
| Recovery and concurrent removal (review 1) | R18.31–18.34 (new) |
| Backend integration (review 4) | R19.17–19.21 (new) |
| Data completeness (review 5) | Glossary: Account_Completeness. R19.22, R19.23 (new); R19.24 per-wallet limits (new, B10) |
| Signer evolution (product owner) | R3.11 (new) |
| Modularity rule (product owner) | R25.10–25.15 (new) |
| Blockers and decisions | B6, B13, B14 updated; B17–B21 added; D17 reopened for product-owner confirmation; D18–D20 added |

### Revision 5 (2026-12-26): product-owner decisions and simplified rollout

| Decision | Requirements changed |
| --- | --- |
| D8: public and free-tier providers only | Glossary: Public_Provider. R20.1, R20.3 reworded; R20.10–20.14 (new); B5, B20 updated; B22, B23 (new); R26.21 (new) |
| D17: exclusions across all chains | D17 decided; B16 updated; R26.19 (new) |
| D18: complete or unavailable | D18 decided; no criteria changed |
| D19: read-only reconciliation during maintenance with emergency override | Glossary: Emergency_Shutdown. R19.19, R19.20 reworded; R19.25, R22.11, R22.12 (new); R26.20 (new) |
| D20: verify Redis before depending on it | Glossary: Submission_Lease reworded. R16.25 reworded; R16.37 rewritten; R16.38 (new); B19 rewritten |
| Simplified rollout (Solana and TRON style) | Glossary: Rollout_Policy reworded, Non_Production_Build added. R1.5, R21.2, R21.3, R22.1, R22.2, R22.8 rewritten; D10 and D11 updated |

The `Stellar_Core` label is unchanged.

### Revision 6 (2026-12-26): correction to D8 and D20

| Decision | Requirements changed |
| --- | --- |
| D8 corrected: reuse existing provider credentials and accounts | Glossary: Public_Provider reworded, Existing_Provider_Credentials added. R20.1, R20.10, R20.11, R20.13 reworded; R20.16 (new); B20 updated; B24 (new) |
| D20 corrected: reuse Redis and shared backend infrastructure | Glossary: Shared_Backend_Infrastructure added. R16.38 reworded; R20.15 (new) |

### Revision 7 (2026-12-26): contract review findings

These changes came from `fomowl_wallet/docs/stellar/contract-v1-review.md` (Codex) and are reflected in Shared_Contract revision 1.0.0-draft.2.

| Finding | Requirements changed |
| --- | --- |
| Live minimum fee instead of a fixed floor | R14.6 reworded; R14.8, R14.9 (new) |
| Coordination without Redis in a replicated or unknown topology | R16.37 rewritten (refuse new relays, keep reconciliation); R16.39, R16.40 (new); D20 text updated |

### Revision 8 (2026-12-26): Codex contract acceptance and pre-implementation reports

These changes came from `fomowl_wallet/docs/stellar/contract-v1-codex-acceptance.md` (Codex), `backend/docs/integrations/stellar-providers.md` and `backend/docs/stellar/dependency-review.md` (Antigravity), and `owllet-core` commit `b0406c1` (Codex, tasks 2.1 and 2.5).

| Source | Requirements changed |
| --- | --- |
| Discovery gap correction: an unresolved index ends the unused run and stays queued; a saved index ends the run without being restored | R18.8 reworded; R18.35 (new) |
| Dependency reviews and core baseline | B2, B6, B13 status recorded |
| Provider and Redis reports | B19, B22, B24 status recorded; B19 and B24 stay unverified for production evidence |

### Revision 9 (2026-12-26): sequence lookup correction, Ankr Stellar RPC and live verification gates

These changes came from Antigravity's conditional acceptance of Shared_Contract revision 1.0.0-draft.2, Codex's agreement with an additional edge case, and the product owner's directions. They are reflected in Shared_Contract revision 1.0.0-draft.3.

| Source | Requirements changed |
| --- | --- |
| Sequence lookup: include failed transactions, compare only the requested source account, keep a definitive result, scan exhaustion and incomplete coverage distinct, allow no observed minimum sequence | R16.41, R16.42 (new) |
| Current balances independent of history loading | R17.12, R19.26 (new) |
| Ankr Stellar RPC as an optional secondary candidate, subject to existing-key compatibility and free-tier access | R20.17 (new); B24 extended |
| Live verification gates separated from offline prerequisites | No criterion changed; B19, B22 and B24 now name the live functionality each one gates |

### Revision 10 (2026-12-28): Source_Lock for rejected but executable entries

R16.9 required releasing the Source_Lock on a Definitive_Rejection, while R16.35, the design's Source_Lock rule and Property 24 keep a rejected entry observed and the lock held until the entry is Envelope_Inert. Releasing the lock early would let a new transaction read the same sequence number while the rejected envelope could still be applied before its `maxTime`. Kiro's independent review of tasks 10.14–11.7 resolved this in favor of the design. The lock is held for at most the Validity_Window (300 seconds) plus one observation. No Shared_Contract change.

| Source | Requirements changed |
| --- | --- |
| Rejected entries keep the Source_Lock until Envelope_Inert, aligned with R16.35 and Property 24 | R16.5, R16.9 |
