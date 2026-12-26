// Shared builders for contract conformance cases. Each case binds a body to an operation and HTTP status.
import { TX, WALLET_IDENTITY } from '../constants.mjs';

export const SCHEMA_VERSION = 'stellar.wallet.v1';
export const NETWORK = TX.network;
export const WALLET = WALLET_IDENTITY;
export const INTENT_ID = '6f1f6c1e-3a52-4c55-9a7e-2b8f1d0c9e41';
/** Current account sequence of the fixture source; its next transaction uses this + 1. */
export const TX_SEQUENCE = TX.sourceAccountSequence;

/** Ledger the gateway observed, 120 s before the canonical envelope maxTime. */
export const OBSERVED = { sequence: 1000123, closeTime: new Date((TX.maxTime - 120) * 1000).toISOString() };
export const LATER = { sequence: 1000130, closeTime: new Date((TX.maxTime - 85) * 1000).toISOString() };
export const COVERAGE = { fromLedger: 900000, toLedger: OBSERVED.sequence, coverageLimited: true };

export function conforms(id, operationId, status, fields) {
  return { id, operationId, networkKey: NETWORK, status, expect: 'conforms', ...fields };
}

/** A case that must fail. `violation` is schema, header, semantic or request. */
export function violates(id, operationId, status, violation, fields) {
  return { id, operationId, networkKey: NETWORK, status, expect: 'violates', violation, ...fields };
}

export function gatewayError(code, message, retryAfterSeconds) {
  return {
    schemaVersion: SCHEMA_VERSION,
    error: { code, message, ...(retryAfterSeconds ? { retryAfterSeconds } : {}) },
  };
}

/** Returns a deep copy with `path` (dot separated) removed or replaced. */
export function mutate(value, path, replacement) {
  const copy = structuredClone(value);
  const keys = path.split('.');
  const last = keys.pop();
  const parent = keys.reduce((node, key) => node[key], copy);
  if (replacement === undefined) delete parent[last];
  else parent[last] = replacement;
  return copy;
}

export function contractDocument(name, requirements, description, cases) {
  return {
    fixtureSet: 'contract',
    kind: 'conformance',
    contract: { schemaVersion: SCHEMA_VERSION, openapi: 'backend/docs/contracts/stellar/v1/openapi.yaml', revision: '1.0.0-draft.3' },
    requirements,
    description,
    validator: 'fomowl_wallet/tools/stellar_fixtures/validate-contract.mjs',
    name,
    cases,
  };
}
