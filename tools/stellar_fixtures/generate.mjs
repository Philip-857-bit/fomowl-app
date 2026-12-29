#!/usr/bin/env node
// Generates the independent Stellar acceptance fixtures (R26) with the pinned @stellar/stellar-sdk.
// Imports no Owllet production code. Uses only public SEP-0005 mnemonics and the testnet passphrase.
// `--check` regenerates in memory and exits nonzero if any committed fixture differs.
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { FixtureWriter } from './lib/output.mjs';
import { generateDerivation } from './lib/sections/derivation.mjs';
import { generateEnvelopes } from './lib/sections/envelopes.mjs';
import { generateNegativeNetwork } from './lib/sections/negative-network.mjs';
import { generateMemo } from './lib/sections/memo.mjs';
import { generateReserves } from './lib/sections/reserves.mjs';
import { generateAssets } from './lib/sections/assets.mjs';
import { generateContract } from './lib/sections/contract.mjs';
import { generateDiscovery } from './lib/sections/discovery.mjs';
import { generateSubmission } from './lib/sections/submission.mjs';
import { generateCompatibility } from './lib/sections/compatibility.mjs';
import { generateMaintenance } from './lib/sections/maintenance.mjs';
import { generateHorizonOnly } from './lib/sections/horizon-only.mjs';
import { generateProviders } from './lib/sections/providers.mjs';

const SECTIONS = [
  generateDerivation, generateEnvelopes, generateNegativeNetwork, generateMemo, generateReserves, generateAssets,
  generateContract, generateDiscovery, generateSubmission, generateCompatibility, generateMaintenance, generateHorizonOnly,
  generateProviders,
];

const check = process.argv.includes('--check');
const workspaceRoot = resolve(dirname(fileURLToPath(import.meta.url)), '../../..');
const writer = new FixtureWriter({ check, workspaceRoot });
for (const section of SECTIONS) section(writer);

if (check && writer.drift.length > 0) {
  console.error(`Fixture drift in ${writer.drift.length} file(s); run \`npm run generate\`:`);
  for (const file of writer.drift) console.error(`  - ${file}`);
  process.exit(1);
}
console.log(`${check ? 'Checked' : 'Wrote'} ${writer.written.length} fixture files${check ? ': no drift' : ''}.`);
