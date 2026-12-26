// R26.7, R26.19, R18: Seed_Discovery and Stellar_Catch_Up_Scan scenarios with expected outcomes.
// Expected outcomes come from a small reference model of R18.6-18.8, 18.12, 18.26-18.27 and 18.35, so every
// scenario is internally consistent. The model is a fixture oracle, not production code.
import { sep5Keypair } from '../keys.mjs';
import { mobile } from '../targets.mjs';

const MAX_ACCOUNTS = 20;
const GAP = 5;
const OTHER_CHAINS = ['evm', 'solana', 'tron', 'bitcoin'];
const UNUSED_STELLAR = { existence: 'not_found', history: 'no_activity_proven' };

/** A Stellar_Catch_Up_Scan consults Stellar only (R18.11); Seed_Discovery consults every chain. */
function evidenceAt(scenario, index) {
  const override = scenario.evidence[index] ?? {};
  const consulted = scenario.scanType === 'stellar_catch_up_scan' ? [] : OTHER_CHAINS;
  const chains = Object.fromEntries(consulted.map((chain) => [chain, override[chain] ?? 'unused']));
  const stellar = scenario.stellarAdmitted ? { ...UNUSED_STELLAR, ...(override.stellar ?? {}) } : null;
  return { chains, stellar };
}

function classify({ chains, stellar }) {
  const positive = Object.values(chains).includes('used') || stellar?.existence === 'found' || stellar?.history === 'activity_found';
  if (positive) return { state: 'used' };
  const pendingChains = OTHER_CHAINS.filter((chain) => chains[chain] === 'failed');
  const stellarPending = stellar !== null && (stellar.existence === 'unavailable' || stellar.history === 'unavailable');
  if (pendingChains.length || stellarPending) {
    return { state: 'pending', recheck: [...pendingChains, ...(stellarPending ? ['stellar'] : [])] };
  }
  return { state: 'unused', coverageLimited: stellar?.history === 'no_activity_in_coverage' };
}

/**
 * Reference model of the gap rule (Codex acceptance, R18.8, R18.27, R18.35). The run counts consecutive
 * definitively unused indexes. Saved and excluded indexes reset it without being restored. A pending index
 * resets it and stays queued for a re-check, so the scan never counts across an unknown index.
 */
function simulate(scenario) {
  const excluded = new Set(scenario.exclusions ?? []);
  const saved = new Set(scenario.alreadySaved ?? []);
  const restored = [];
  const pending = [];
  let unusedRun = 0;
  let coverageLimited = false;
  let lastIndexChecked = -1;
  for (let index = 0; index < MAX_ACCOUNTS && unusedRun < GAP; index += 1) {
    lastIndexChecked = index;
    if (saved.has(index) || excluded.has(index)) {
      unusedRun = 0;
      continue;
    }
    const result = classify(evidenceAt(scenario, index));
    if (result.state === 'used') {
      unusedRun = 0;
      restored.push(index);
    } else if (result.state === 'pending') {
      unusedRun = 0;
      pending.push({ index, recheck: result.recheck });
    } else {
      unusedRun += 1;
      coverageLimited ||= result.coverageLimited;
    }
  }
  return {
    restoredIndexes: restored,
    pendingRechecks: pending,
    lastIndexChecked,
    stellarRequestsMade: scenario.stellarAdmitted,
    messages: [
      ...(pending.some((entry) => entry.recheck.includes('stellar')) ? ['stellar_check_failed_will_retry'] : []),
      ...(coverageLimited ? ['older_stellar_history_not_checked_offer_manual_add'] : []),
    ],
  };
}

/**
 * Resolves one pending Stellar re-check. Because a pending index reset the run, the scan already checked a
 * full gap after it, so resolution never needs to extend the scan; generation fails if that ever breaks.
 */
function resolvePending(definition, outcome, index, stellar) {
  const resolved = { ...definition, evidence: { ...definition.evidence, [index]: { ...definition.evidence[index], stellar } } };
  const rescan = simulate(resolved);
  if (rescan.lastIndexChecked > outcome.lastIndexChecked) throw new Error(`resolving index ${index} would extend the scan`);
  const used = classify(evidenceAt(resolved, index)).state === 'used';
  return {
    stellarResult: stellar,
    saveGuard: used ? 'permits' : 'not_called',
    restoredIndexes: used ? [...outcome.restoredIndexes, index].sort((a, b) => a - b) : outcome.restoredIndexes,
    pendingRechecks: outcome.pendingRechecks.filter((entry) => entry.index !== index),
    scanExtended: false,
  };
}

const address = (index) => sep5Keypair('test1', index).publicKey();

function scenario(id, requirements, description, definition, extra = {}) {
  const full = { stellarAdmitted: true, evidence: {}, ...definition };
  const addresses = Object.fromEntries(Object.keys(full.evidence).map((index) => [index, address(Number(index))]));
  return { id, requirements, description, ...full, stellarAddresses: addresses, expected: { ...simulate(full), ...extra } };
}

function stellarScenarios() {
  const outage = Object.fromEntries(Array.from({ length: MAX_ACCOUNTS }, (_, index) => [index, { stellar: { existence: 'unavailable', history: 'unavailable' } }]));
  outage[0].evm = 'used';
  outage[1].solana = 'used';
  return [
    scenario('merged_account_older_than_display_window', ['18.2', '18.6', '18.20'], 'Index 0 was merged 200 days ago; history evidence still proves use.', {
      evidence: { 0: { stellar: { existence: 'not_found', history: 'activity_found', mergedDaysAgo: 200 } } },
    }),
    scenario('in_coverage_versus_unavailable', ['18.4', '18.5', '18.7', '18.8', '18.21', '18.22', '18.23'], 'Coverage-limited negatives count as unused; unavailable results never do.', {
      evidence: {
        0: { evm: 'used' },
        1: { stellar: { existence: 'not_found', history: 'no_activity_in_coverage' } },
        2: { stellar: { existence: 'unavailable', history: 'unavailable' } },
      },
    }),
    scenario('timeout_then_successful_retry', ['18.8', '18.16', '18.31'], 'Index 1 times out, then the re-check proves activity and the save guard permits saving.', {
      evidence: { 0: { evm: 'used' }, 1: { stellar: { existence: 'unavailable', history: 'unavailable', cause: 'timeout' } } },
    }, { recheck: { index: 1, result: { existence: 'found', history: 'activity_found' }, saveGuard: 'permits', restoredIndexes: [1] } }),
    scenario('other_chains_restore_during_stellar_outage', ['18.8', '18.9', '18.33'], 'Every Stellar check fails; EVM and Solana evidence still restores their accounts.', { evidence: outage }),
    scenario('rollout_disabled', ['18.10'], 'Stellar is not admitted: zero Stellar requests and unchanged discovery for other chains.', {
      stellarAdmitted: false, evidence: { 0: { evm: 'used' }, 2: { tron: 'used' } },
    }),
    scenario('catch_up_scan_after_admission', ['18.11', '18.12', '18.34'], 'Indexes 0 and 1 were saved before Stellar was admitted; the catch-up scan finds Stellar-only use at index 3.', {
      scanType: 'stellar_catch_up_scan', alreadySaved: [0, 1],
      evidence: { 0: { evm: 'used' }, 1: { evm: 'used' }, 3: { stellar: { existence: 'found', history: 'activity_found' } } },
    }),
    scenario('both_stellar_and_other_chain_fail', ['18.33'], 'Index 1 keeps pending re-checks for both Bitcoin and Stellar.', {
      evidence: { 0: { evm: 'used' }, 1: { bitcoin: 'failed', stellar: { existence: 'unavailable', history: 'unavailable' } } },
    }),
    scenario('removed_account_stays_excluded', ['18.24', '18.25', '18.26', '18.27', '18.28'], 'Index 2 (Stellar-used) was removed and the checkpoint deleted; a rescan counts it as used without restoring it.', {
      exclusions: [2], checkpointDeleted: true,
      evidence: { 0: { evm: 'used' }, 2: { stellar: { existence: 'found', history: 'activity_found' } } },
    }, { afterExplicitManualAdd: { index: 2, restored: true, exclusionRemoved: true } }),
    scenario('exclusion_added_during_scan', ['18.13', '18.31'], 'The user removes index 1 while its check is in flight; the save guard re-reads the exclusion set and refuses to save.', {
      evidence: { 0: { evm: 'used' }, 1: { stellar: { existence: 'found', history: 'activity_found' } } },
      events: [{ at: 'before_save', index: 1, action: 'user_removes_account' }],
    }, { saveGuard: { index: 1, decision: 'refuse', reason: 'index_in_discovery_exclusion' }, finalRestoredIndexes: [0] }),
  ];
}

/** Codex gap regression: saved 0, unused 1-4, pending 5, unused 6, funded 7, for both scan types. */
function gapScenarios() {
  const funded = { existence: 'found', history: 'activity_found' };
  return ['seed_discovery', 'stellar_catch_up_scan'].map((scanType) => {
    const definition = {
      stellarAdmitted: true, scanType, alreadySaved: [0],
      evidence: { 5: { stellar: { existence: 'unavailable', history: 'unavailable', cause: 'timeout' } }, 7: { stellar: funded } },
    };
    const outcome = simulate(definition);
    if (!outcome.restoredIndexes.includes(7)) throw new Error('gap regression must discover index 7');
    return scenario(`pending_breaks_unused_run_${scanType}`, ['18.8', '18.12', '18.16', '18.35'],
      'Saved index 0, unused 1-4, pending 5, unused 6, funded 7. The pending index ends the unused run, so the scan ' +
      'reaches and restores 7, keeps 5 queued, and stops after five unused indexes past 7. Counting across 5 would ' +
      'have stopped at 6 and missed 7.',
      definition,
      {
        resolutions: {
          resolvedAsUsed: resolvePending(definition, outcome, 5, funded),
          resolvedAsUnused: resolvePending(definition, outcome, 5, { existence: 'not_found', history: 'no_activity_in_coverage' }),
        },
      });
  });
}

function regressionScenarios() {
  return OTHER_CHAINS.flatMap((chain) => [
    scenario(`regression_${chain}_removed_not_restored`, ['18.26', '26.19'], `A removed index with ${chain} activity is never restored by discovery.`, {
      exclusions: [1], evidence: { 0: { [chain]: 'used' }, 1: { [chain]: 'used' } },
    }),
    scenario(`regression_${chain}_never_removed_unchanged`, ['26.19'], `Without exclusions the guard does not change the ${chain} discovery result.`, {
      evidence: { 0: { [chain]: 'used' }, 1: { [chain]: 'used' } },
    }),
  ]);
}

export function generateDiscovery(writer) {
  writer.write(mobile('discovery'), 'scenarios.json', {
    fixtureSet: 'discovery',
    requirements: ['18.6', '18.7', '18.8', '18.9', '18.10', '18.11', '18.12', '18.26', '18.27', '18.35', '26.7'],
    description:
      'Per-index evidence for Seed_Discovery and the Stellar_Catch_Up_Scan (20 accounts, gap of 5 consecutive ' +
      'definitively unused indexes). Chains default to `unused` and Stellar to `not_found`/`no_activity_proven` unless ' +
      'overridden; the catch-up scan consults Stellar only. Saved and excluded indexes reset the unused run without ' +
      'being restored. A pending index also resets the run and stays queued for a re-check (Codex acceptance, 2026-12-26).',
    limits: { maxAccounts: MAX_ACCOUNTS, gap: GAP },
    cases: [...stellarScenarios(), ...gapScenarios()],
  });
  writer.write(mobile('discovery'), 'cross-chain-regression.json', {
    fixtureSet: 'discovery',
    requirements: ['18.26', '18.27', '18.31', '26.19'],
    description: 'Discovery_Exclusion and save-guard regression cases for EVM, Solana, TRON and Bitcoin.',
    limits: { maxAccounts: MAX_ACCOUNTS, gap: GAP },
    cases: regressionScenarios(),
  });
}
