// R26.20, R19.16-19.20, R19.25, D19: policy x endpoint matrix from maintenance.md as executable cases.
import { backend } from '../targets.mjs';

const ENDPOINTS = [
  ['GET', '/capabilities'], ['GET', '/ledger'], ['GET', '/fees'], ['GET', '/assets'],
  ['POST', '/account'], ['POST', '/account-sequence'], ['POST', '/transaction'], ['POST', '/sequence-lookup'],
  ['POST', '/history'], ['POST', '/destination'], ['POST', '/activity'], ['POST', '/submit'],
];
const RECONCILIATION = new Set(['/ledger', '/account-sequence', '/transaction', '/sequence-lookup']);
const NEW_ACTIVITY = new Set(['/destination', '/activity', '/submit']);

const POLICIES = {
  normal: {},
  stellar_disabled: { stellarEnabled: false },
  maintenance_read_only: { maintenanceMode: 'read_only' },
  maintenance_full: { maintenanceMode: 'full' },
  degraded_startup: { maintenanceMode: 'full', source: 'RuntimeConfigSnapshot::degraded()' },
  transfers_disabled: { transfersEnabled: false },
  emergency_shutdown: { stellarEmergencyShutdown: true },
  emergency_shutdown_in_full_maintenance: { stellarEmergencyShutdown: true, maintenanceMode: 'full' },
};

/** Expected decision per maintenance.md. Block bodies name the gateway code or the legacy body kind. */
function decide(policy, path) {
  if (policy.stellarEmergencyShutdown) {
    return path === '/capabilities'
      ? { decision: 'allow', httpStatus: 200, body: 'capabilities_unavailable', providerCalls: 0 }
      : { decision: 'block', httpStatus: 503, body: 'STELLAR_EMERGENCY_SHUTDOWN', providerCalls: 0 };
  }
  if (policy.maintenanceMode === 'full') {
    return path === '/capabilities' || RECONCILIATION.has(path)
      ? { decision: 'allow', reason: path === '/capabilities' ? 'config_only' : 'read_only_reconciliation' }
      : { decision: 'block', httpStatus: 503, body: 'legacy_maintenance', retryAfterHeader: 'equals_body_retryAfterSeconds' };
  }
  if (policy.maintenanceMode === 'read_only') {
    return path === '/submit' ? { decision: 'block', httpStatus: 503, body: 'legacy_maintenance', retryAfterHeader: 'equals_body_retryAfterSeconds' } : { decision: 'allow' };
  }
  if (policy.stellarEnabled === false) {
    return NEW_ACTIVITY.has(path) ? { decision: 'block', httpStatus: 503, body: 'STELLAR_DISABLED', providerCalls: 0 } : { decision: 'allow' };
  }
  if (policy.transfersEnabled === false) {
    return path === '/submit' ? { decision: 'block', httpStatus: 503, body: 'legacy_feature_disabled', retryAfterHeader: 'absent' } : { decision: 'allow' };
  }
  return { decision: 'allow' };
}

function cases() {
  return Object.entries(POLICIES).flatMap(([policyId, policy]) =>
    ENDPOINTS.map(([method, path]) => ({
      id: `${policyId}${path.replaceAll('/', '__').replaceAll('-', '_')}`,
      policy: { stellarEnabled: true, stellarEmergencyShutdown: false, maintenanceMode: 'off', transfersEnabled: true, ...policy },
      request: { method, path: `/api/blockchain/networks/stellar:testnet/stellar/v1${path}`, authenticated: method === 'POST' },
      expected: { ...decide(policy, path), ...(method === 'POST' ? { sessionAuthEnforced: true, perWalletRateLimitEnforced: true } : {}) },
    })),
  );
}

export function generateMaintenance(writer) {
  writer.write(backend('maintenance'), 'policy-matrix.json', {
    fixtureSet: 'maintenance',
    requirements: ['19.16', '19.18', '19.19', '19.20', '19.25', '22.11', '26.20'],
    description:
      'Every Stellar endpoint under every policy row of maintenance.md. Read-only reconciliation (/ledger, ' +
      '/account-sequence, /transaction, /sequence-lookup) succeeds in read_only and full maintenance; Emergency_Shutdown ' +
      'blocks everything except the config-only capabilities response. Blocked requests make no provider call.',
    cases: cases(),
  });
}
