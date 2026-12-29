// R20.1, R20.10-20.12, R20.16, R20.17: pubnet provider candidate selection (providers.md, revision
// 1.0.0-draft.3). Expected lists come from a reference model of the fixed candidate order; a candidate is
// usable only when its key is present (if it needs one) and its startup probe passed with that key.
import { backend } from '../targets.mjs';

const CANDIDATES = {
  horizon: [
    { slot: 'override', needs: 'STELLAR_HORIZON_URL' },
    { slot: 'ankr_horizon', needs: 'ANKR_API_KEY' },
    { slot: 'sdf_horizon', needs: null },
  ],
  rpc: [
    { slot: 'override', needs: 'STELLAR_RPC_URL' },
    { slot: 'alchemy_rpc', needs: 'ALCHEMY_API_KEY' },
    { slot: 'ankr_rpc', needs: 'ANKR_API_KEY' },
  ],
};

function select(role, env, probes) {
  return CANDIDATES[role]
    .filter(({ slot, needs }) => (needs === null || env.includes(needs)) && (probes[slot === 'override' ? `${role}_override` : slot] ?? 'pass') === 'pass')
    .map(({ slot }) => slot);
}

function scenario(id, description, env, probes = {}) {
  const horizon = select('horizon', env, probes);
  const rpc = select('rpc', env, probes);
  return {
    id, description, network: 'stellar:pubnet',
    environment: { present: env },
    probes,
    expected: { horizon, rpc, mode: rpc.length === 0 ? 'horizon_only' : 'horizon_and_rpc', readFailoverOrder: { horizon, rpc }, writeFailover: 'none_after_uncertain_relay' },
  };
}

function cases() {
  const keys = ['ALCHEMY_API_KEY', 'ANKR_API_KEY'];
  return [
    scenario('existing_keys_all_probes_pass', 'Both existing keys work: Alchemy is the primary RPC and Ankr RPC the optional secondary.', keys),
    scenario('ankr_rpc_plan_denied', 'Owllet\'s Ankr plan, including the free tier, does not serve Stellar RPC; the candidate is skipped without new configuration.', keys, { ankr_rpc: 'plan_denied' }),
    scenario('ankr_rpc_key_path_incompatible', 'The existing Ankr key is rejected on the keyed RPC path; the candidate is skipped.', keys, { ankr_rpc: 'auth_failed' }),
    scenario('alchemy_unavailable_ankr_rpc_used', 'Alchemy does not serve Stellar for this key; Ankr RPC becomes the only RPC candidate.', keys, { alchemy_rpc: 'plan_denied' }),
    scenario('no_rpc_candidate_horizon_only', 'Neither RPC candidate passes its probe; the gateway runs Horizon-only.', keys, { alchemy_rpc: 'plan_denied', ankr_rpc: 'plan_denied' }),
    scenario('ankr_key_absent', 'Without ANKR_API_KEY neither Ankr candidate exists; the keyless public Ankr endpoint is never used.', ['ALCHEMY_API_KEY']),
    scenario('no_keys', 'No existing keys: SDF public Horizon only, with zero Stellar configuration.', []),
    scenario('override_first', 'An operator override is placed first in its list; shared keys are never appended to it.', [...keys, 'STELLAR_RPC_URL']),
    scenario('ankr_probe_wrong_passphrase', 'Ankr RPC reports a different network passphrase; the candidate is skipped.', keys, { ankr_rpc: 'wrong_network' }),
  ];
}

export function generateProviders(writer) {
  writer.write(backend('providers'), 'candidates.json', {
    fixtureSet: 'providers',
    requirements: ['20.1', '20.10', '20.11', '20.12', '20.16', '20.17'],
    description:
      'Pubnet candidate selection from existing credentials. Probe results other than `pass` skip the candidate. ' +
      'Ankr Stellar RPC is an optional secondary RPC candidate used only when the existing key works on its keyed ' +
      'path and the current plan, including the free tier, serves Stellar (B24, unverified). Testnet always uses SDF.',
    candidateOrder: CANDIDATES,
    cases: cases(),
  });
}
