// Cross-field and request/response invariants that JSON Schema cannot express.
import { MuxedAccount, Transaction } from '@stellar/stellar-sdk';
import { PASSPHRASES } from '../constants.mjs';

const big = (value) => BigInt(value);
const time = (value) => Date.parse(value);

function checkCoverage(body, observed, errors) {
  const coverage = body?.coverage;
  if (!coverage) return;
  if (coverage.fromLedger > coverage.toLedger) errors.push('coverage.fromLedger exceeds coverage.toLedger');
  if (observed && coverage.toLedger > observed.sequence) errors.push('coverage.toLedger exceeds observedLedger.sequence');
}

function checkLedgerEvidence(ledger, closeTime, observed, errors, label) {
  if (ledger === undefined || !observed) return;
  if (ledger > observed.sequence) errors.push(`${label} ledger is newer than observedLedger`);
  if (closeTime && time(closeTime) > time(observed.closeTime)) errors.push(`${label} closeTime is after observedLedger.closeTime`);
}

function computedHash(request, networkKey) {
  try {
    return Buffer.from(new Transaction(request.envelopeXdr, PASSPHRASES[networkKey]).hash()).toString('hex');
  } catch {
    return null;
  }
}

const checks = {
  getFees(_request, body, errors) {
    const [base, economy, normal, priority] = [
      body.baseFeeStroops, body.economyPerOpStroops, body.normalPerOpStroops, body.priorityPerOpStroops,
    ].map(big);
    if (economy < base) errors.push('economy fee is below the network minimum baseFeeStroops');
    if (!(economy <= normal && normal <= priority)) errors.push('fee percentiles are not ordered economy <= normal <= priority');
  },
  postAccount(request, body, errors) {
    if (body.result === 'found' && body.account.accountId !== request.accountId) {
      errors.push('account.accountId differs from the requested accountId');
    }
  },
  postAccountSequence(_request, body, errors) {
    if (body.observation && Number.isNaN(time(body.observation.closeTime))) errors.push('observation.closeTime is not a time');
  },
  postDestination(request, body, errors) {
    const muxed = request.destination.startsWith('M');
    if (muxed !== (body.muxedId !== undefined)) errors.push('muxedId presence does not match the destination type');
    const base = muxed ? MuxedAccount.fromAddress(request.destination, '0') : null;
    const expectedBase = muxed ? base.baseAccount().accountId() : request.destination;
    if (body.baseAccount !== expectedBase) errors.push('baseAccount differs from the destination base account');
    if (muxed && body.muxedId !== base.id()) errors.push('muxedId differs from the M_Address id');
    if ((request.asset !== undefined) !== (body.trustline !== undefined)) errors.push('trustline presence does not match the request asset');
  },
  postActivity(request, body, errors) {
    const requested = [...request.accountIds].sort();
    const returned = body.results.map((result) => result.accountId).sort();
    if (JSON.stringify(requested) !== JSON.stringify(returned)) errors.push('results do not cover exactly the requested accountIds');
    for (const result of body.results) checkCoverage(result, body.observedLedger, errors);
  },
  postHistory(_request, body, errors) {
    checkCoverage(body, null, errors);
  },
  postSubmit(request, body, errors, { networkKey }) {
    const hash = computedHash(request, networkKey);
    if (!hash) return errors.push('request envelopeXdr does not decode as ENVELOPE_TYPE_TX');
    if (hash !== request.expectedTransactionHash) errors.push('expectedTransactionHash differs from the computed hash');
    if (body.transactionHash !== hash) errors.push('response transactionHash differs from the computed hash');
  },
  postTransaction(request, body, errors) {
    if (body.transactionHash !== request.transactionHash) errors.push('transactionHash differs from the request');
    checkLedgerEvidence(body.ledger, body.closeTime, body.observedLedger, errors, 'transaction');
    checkCoverage(body, body.observedLedger, errors);
  },
  postSequenceLookup(request, body, errors) {
    checkCoverage(body, null, errors);
    if (body.result === 'found') {
      if (body.transaction.sourceAccount !== request.accountId) errors.push('transaction.sourceAccount differs from the request');
      if (body.transaction.sourceAccountSequence !== request.sequence) errors.push('transaction.sourceAccountSequence differs from the request');
      return;
    }
    const min = body.scannedMinSequence === null ? null : big(body.scannedMinSequence);
    const target = big(request.sequence);
    if (body.scanStop === 'passed_target' && !(min < target)) errors.push('passed_target requires scannedMinSequence below the requested sequence');
    if (body.scanStop !== 'passed_target' && min !== null && min <= target) {
      errors.push(`${body.scanStop} with scannedMinSequence at or below the requested sequence must be found or passed_target`);
    }
  },
};

/** Retry-After must agree with every retry hint in the body. */
function retryHeaderErrors(status, headers, body) {
  const errors = [];
  const header = headers?.['Retry-After'];
  const seconds = header === undefined ? undefined : Number(header);
  if (status === 429) {
    const hint = body?.error?.retryAfterSeconds ?? Number(/retry in (\d+)/.exec(body?.message ?? '')?.[1]);
    if (seconds !== hint) errors.push('Retry-After header differs from the body retry hint');
  }
  if (body?.code === 'MAINTENANCE_MODE' && seconds !== body.retryAfterSeconds) errors.push('Retry-After header differs from maintenance retryAfterSeconds');
  if (body?.code === 'FEATURE_DISABLED' && seconds !== undefined) errors.push('FEATURE_DISABLED is sent without Retry-After');
  if (status === 503 && body?.error?.retryAfterSeconds !== undefined && seconds !== body.error.retryAfterSeconds) {
    errors.push('Retry-After header differs from error.retryAfterSeconds');
  }
  return errors;
}

export function semanticErrors(testCase) {
  const errors = retryHeaderErrors(testCase.status, testCase.headers, testCase.body);
  const check = checks[testCase.operationId];
  if (check && testCase.status >= 200 && testCase.status < 300) {
    check(testCase.request ?? {}, testCase.body, errors, testCase);
  }
  return errors;
}
