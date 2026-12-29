// Trimmed Horizon exchanges for provider-level fixtures. Field names follow the responses Antigravity
// recorded from public SDF and Ankr Horizon on 2026-12-26 (backend/docs/integrations/stellar-providers.md).
// Ledger numbers and close times are synthetic and spaced 5 s apart so every case is self-consistent.
import { TX, USDC_ISSUERS } from './constants.mjs';

export const BASE_LEDGER = 1000123;
export const ELDER_LEDGER = 900000;

/** Close time of synthetic ledger `sequence`; BASE_LEDGER closes 120 s before the canonical maxTime. */
export function closeTimeOf(sequence) {
  return new Date((TX.maxTime - 120 + (sequence - BASE_LEDGER) * 5) * 1000).toISOString();
}

export const observed = (sequence) => ({ sequence, closeTime: closeTimeOf(sequence) });

/** Exact, immutable ledger lookup. `reportedSequence` lets a case return a mismatched ledger. */
export function ledgerLookup(sequence, { reportedSequence = sequence, status = 200 } = {}) {
  if (status !== 200) return { request: `GET /ledgers/${sequence}`, status };
  return {
    request: `GET /ledgers/${sequence}`,
    status,
    response: {
      sequence: reportedSequence, closed_at: closeTimeOf(reportedSequence),
      base_fee_in_stroops: 100, base_reserve_in_stroops: 5000000, protocol_version: 30,
    },
  };
}

export function root(latestLedger, elder = ELDER_LEDGER) {
  return {
    request: 'GET /',
    response: {
      network_passphrase: 'Test SDF Network ; September 2015', current_protocol_version: 30,
      history_latest_ledger: latestLedger, history_latest_ledger_closed_at: closeTimeOf(latestLedger), history_elder_ledger: elder,
    },
  };
}

/** GET /accounts/{id}. `latestLedger: null` omits the Latest-Ledger header. */
export function accountRead(id, { latestLedger = BASE_LEDGER, lastModified = 1000001, memoRequired = false, found = true } = {}) {
  const responseHeaders = latestLedger === null ? {} : { 'Latest-Ledger': String(latestLedger) };
  if (!found) return { request: `GET /accounts/${id}`, status: 404, responseHeaders };
  return {
    request: `GET /accounts/${id}`,
    status: 200,
    responseHeaders,
    response: {
      account_id: id, sequence: TX.sourceAccountSequence, subentry_count: 1, num_sponsoring: 0, num_sponsored: 0,
      last_modified_ledger: lastModified,
      thresholds: { low_threshold: 0, med_threshold: 0, high_threshold: 0 },
      flags: { auth_required: false, auth_revocable: false, auth_immutable: false, auth_clawback_enabled: false },
      signers: [{ key: id, weight: 1, type: 'ed25519_public_key' }],
      data: memoRequired ? { 'config.memo_required': 'MQ==' } : {},
      balances: [
        {
          asset_type: 'credit_alphanum4', asset_code: 'USDC', asset_issuer: USDC_ISSUERS['stellar:testnet'],
          balance: '5.0000000', limit: '922337203685.4775807', buying_liabilities: '0.0000000', selling_liabilities: '0.0000000',
          last_modified_ledger: lastModified, is_authorized: true, is_authorized_to_maintain_liabilities: true, is_clawback_enabled: false,
        },
        { asset_type: 'native', balance: '25.0000000', buying_liabilities: '0.0000000', selling_liabilities: '0.0000000' },
      ],
    },
  };
}

export function txRecord({ hash, sourceAccount, sequence, successful = true, ledger = 1000120 }) {
  return {
    hash, successful, ledger, created_at: closeTimeOf(ledger), fee_charged: '100',
    source_account: sourceAccount, source_account_sequence: sequence,
  };
}
