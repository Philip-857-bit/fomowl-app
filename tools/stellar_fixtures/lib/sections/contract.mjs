// R26.6, R19: contract conformance fixtures, copied into both repositories.
import { contractDocument } from '../contract-cases/common.mjs';
import { readCases } from '../contract-cases/reads.mjs';
import { activityHistoryCases } from '../contract-cases/activity-history.mjs';
import { submissionCases } from '../contract-cases/submission.mjs';
import { errorCases } from '../contract-cases/errors.mjs';
import { shared } from '../targets.mjs';

const FILES = [
  ['reads.json', ['19.2', '19.10', '19.22', '26.6'], 'Capabilities, ledger, fees, assets, account, sequence observation and destination preflight.', readCases],
  ['activity-history.json', ['17.4', '18.1', '19.10', '26.6'], 'Discovery evidence and history pages with every memo encoding.', activityHistoryCases],
  ['submission.json', ['16.9', '16.12', '16.13', '16.22', '16.26', '19.14', '26.6'], 'Submit outcomes, status evidence and bounded sequence lookup, bound to a signed testnet envelope.', submissionCases],
  ['errors.json', ['19.4', '19.6', '19.9', '19.24', '19.25', '26.6'], 'Gateway error bodies and the exact legacy middleware bodies (B18).', errorCases],
];

export function generateContract(writer) {
  for (const [file, requirements, description, build] of FILES) {
    writer.write(shared('contract'), file, contractDocument(file.replace('.json', ''), requirements, description, build()));
  }
}
