# Owllet native Stellar integration

Open the parent fomowlwallet workspace in Kiro. Use Feature Spec, Requirements-First. Paste the following instructions into Kiro.

---

Act as Owllet's specification and validation lead. Prepare a master feature spec named stellar-native-integration. This is a planning pass only. Write only the spec documents. Do not implement code, modify dependencies, run implementation workflows, open PRs, access secrets, or submit transactions.

## Start with the existing architecture

Read applicable AGENTS.md, Graphify reports and available wiki indexes, Kiro steering, and repository documentation. Inspect the Flutter app in fomowl_wallet/ and Rust backend in backend/. These are separate repositories. Locate the pinned owllet-core revision via fomowl_wallet/rust/Cargo.toml. Inspect it if available and flag any unverified interfaces. Never infer that a proposed file or API already exists.

Trace Bitcoin and other chain implementations for account grouping, seed discovery, manual account creation, vault migration, Flutter–Rust bindings, portfolio, sends, history, localization and network configuration. Cite the actual paths and symbols. Use official Stellar documentation and public MetaMask Stellar code as references. Preserve Owllet's existing architecture and self-custody model.

## Deliverables and checkpoints

Use .kiro/specs/stellar-native-integration/ in the parent workspace. Draft requirements.md first with numbered, testable acceptance criteria. Pause for review. After approval, produce design.md with diagrams, state transitions, failure handling and versioned API contracts including example payloads. Pause for review. Then produce tasks.md with task IDs, dependencies, owner, repo, files, verification commands and links to acceptance criteria. Include the proposed location for a version-controlled copy of the shared contracts, since the parent workspace may not be tracked.

## MVP requirements

1. Derive and display each user's own G-address and QR offline with zero XLM. Use Ed25519, hardened Stellar path m/44'/148'/i', public test vectors and account-index compatibility checks. Keep secret material and signing within the existing local vault and Rust signing boundary. Verify the derived address before signing. Separate testnet and public network state and signing passphrases.
2. Distinguish address available, activation unknown, unactivated, active, and funded but insufficient spendable balance. A timeout never proves inactivity. Show activation guidance without blocking address copy. Users do not need a memo to receive into their own dedicated account.
3. MVP uses sender-funded activation. For an absent standard destination use CreateAccount with XLM and a live minimum starting balance, after explicit review. For an existing account use Payment. Explain what the sender or exchange must support. Handle destination activation races by refreshing and requesting confirmation for any changed operation. Never silently change asset, amount, destination or memo. Do not advertise direct ordinary USDC deposits before activation and a valid trustline.
4. Calculate reserves from current ledger values, subentries, sponsoring and sponsored counts. Include liabilities and fees in spendability. Show total, reserved and spendable balances separately. Use exact integer stroops or decimal strings. Cover XLM-only activation, zero spendable balance, trustline creation/removal and issuer-specific assets including USDC. Validate issuer, trustline capacity and authorization. Never trust a symbol alone.
5. For sends support optional transaction memos and enforce SEP-29 on applicable G destinations. Handle missing, invalid, unavailable and required memo checks. Absence of a flag does not prove an exchange accepts deposits without a memo. Preserve the exact memo and type from QR, payment requests, provider instructions or manual entry through confirmation, signed XDR and history. Never guess a type from numeric text or silently truncate. Test text boundaries in UTF-8 bytes, unsigned 64-bit IDs without precision loss, hash and return-hash validation, and conflicting inputs. Explain that memos are public. Support muxed M destinations for compatible payments, preserve their embedded ID, avoid duplicate routing instructions and reject unsupported combinations explicitly.
6. Recovery must discover Stellar-only accounts, preserve manual gap filling, resume after lock or outage, and handle concurrent imports and wallet removal. Show retry state. Verify transaction sequence, fees, network, operation list, destination, asset, amount and memo locally before signing. Include bounded retries, duplicate prevention, unknown submission outcomes, ledger reconciliation and final history.
7. Route provider access through Owllet's backend. No wallet secrets leave the device. Keep provider credentials server-side. Specify account lookup, activation, balance, fee, metadata, history, submission and status contracts, rate limits and failure semantics. Include localized mobile copy and accessible error states.

## Options and later phases

Compare sender-funded activation with an optional sponsored account and trustline plus fee-bump transactions. Explain locked capital versus fees, consent, quotas, abuse controls, budget limits and revocation constraints. Do not assume Owllet will subsidize users. Keep sponsorship, swap/bridge, cash-in, Soroban and dApp connectivity separate from MVP.

## Parallel delivery

Codex owns shared Rust core, Flutter integration and final integration. Antigravity owns backend services and contract tests. Kiro owns specs, independent acceptance fixtures and validation planning. Identify shared contract decisions that must be agreed before parallel work, single-writer file ownership, isolated per-repo worktrees and rollback conditions. Propose focused feature-pipeline runs for later execution. Do not launch them. Use public fixtures and testnet only for planned validation. Require independent signing review and explicit mainnet readiness approval.

End the first pass with the requirements, open product decisions and blockers. Stop before design or implementation.
