#!/usr/bin/env node
// Validates every contract conformance fixture against Shared_Contract v1 (OpenAPI 3.1 schemas, declared
// response codes, required headers and semantic invariants). Exits nonzero when any case disagrees with
// its declared expectation. Runs offline; makes no network calls.
import { readdirSync, readFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { OpenApiContract, formatAjvErrors } from './lib/contract/openapi.mjs';
import { semanticErrors } from './lib/contract/semantics.mjs';
import { CONTRACT_FIXTURE_DIR, CONTRACT_PACKAGE_DIR } from './lib/targets.mjs';

const verbose = process.argv.includes('--verbose');
const workspaceRoot = resolve(dirname(fileURLToPath(import.meta.url)), '../../..');
const contract = new OpenApiContract(join(workspaceRoot, CONTRACT_PACKAGE_DIR, 'openapi.yaml'));

function evaluate(testCase) {
  const found = { schema: [], header: [], semantic: [], request: [] };
  if (testCase.request) {
    const validateRequest = contract.request(testCase.operationId);
    if (validateRequest && !validateRequest(testCase.request)) found.request = formatAjvErrors(validateRequest.errors);
  }
  if (testCase.target === 'request') return found;
  const response = contract.response(testCase.operationId, testCase.status);
  if (!response) {
    found.schema.push(`status ${testCase.status} is not declared for ${testCase.operationId}`);
    return found;
  }
  if (!response.validate(testCase.body)) found.schema = formatAjvErrors(response.validate.errors);
  found.header = contract.headerErrors(response.headers, testCase.headers);
  if (found.schema.length === 0) found.semantic = semanticErrors(testCase);
  return found;
}

function verdict(testCase, found) {
  const categories = Object.entries(found).filter(([, errors]) => errors.length > 0).map(([name]) => name);
  if (testCase.expect === 'conforms') {
    return categories.length === 0 ? null : `expected to conform, found ${categories.join(', ')}: ${Object.values(found).flat().join('; ')}`;
  }
  if (!categories.includes(testCase.violation)) {
    return `expected a ${testCase.violation} violation, found ${categories.length ? categories.join(', ') : 'none'}`;
  }
  return null;
}

const directory = join(workspaceRoot, CONTRACT_FIXTURE_DIR);
const files = readdirSync(directory).filter((name) => name.endsWith('.json')).sort();
let total = 0;
const failures = [];
const operationsSeen = new Set();
for (const file of files) {
  const document = JSON.parse(readFileSync(join(directory, file), 'utf8'));
  for (const testCase of document.cases) {
    total += 1;
    operationsSeen.add(testCase.operationId);
    const found = evaluate(testCase);
    const problem = verdict(testCase, found);
    if (problem) failures.push(`${file} ${testCase.id}: ${problem}`);
    if (verbose && testCase.expect === 'violates') console.log(`${testCase.id}: ${found[testCase.violation].slice(0, 3).join(' | ')}`);
  }
}

const missingOperations = [...contract.operations.keys()].filter((id) => !operationsSeen.has(id));
for (const id of missingOperations) failures.push(`no conformance case covers ${id}`);

if (failures.length > 0) {
  console.error(`Contract validation failed (${failures.length} of ${total} cases or checks):`);
  for (const failure of failures) console.error(`  - ${failure}`);
  process.exit(1);
}
console.log(`Contract validation passed: ${total} cases across ${files.length} files cover ${operationsSeen.size} operations.`);
