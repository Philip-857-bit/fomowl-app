// R26.21, B22: provider exchanges for a Horizon-only deployment (no Stellar RPC) and the expected
// gateway responses. Payloads are trimmed to the fields the gateway reads. `rule` records the evidence:
// `verified_public_endpoints` means Antigravity confirmed the fields on public SDF and Ankr Horizon
// (2026-12-26); `unverified_relay` means no relay was performed, so success shapes are documented only.
import { xdr } from '@stellar/stellar-sdk';
import { describeTransaction } from '../envelope.mjs';
import { signedCanonical } from '../intents.mjs';
import { ROLES } from '../keys.mjs';
import { TX } from '../constants.mjs';
import { ELDER_LEDGER, closeTimeOf, root, txRecord } from '../horizon-records.mjs';
import { horizonReadCases } from './horizon-only-reads.mjs';
import { horizonSequenceLookupCases } from './horizon-only-sequence-lookup.mjs';
import { backend } from '../targets.mjs';

const STATUS_LEDGER = 1000130;
const NEXT_SEQUENCE = String(BigInt(TX.sourceAccountSequence) + 1n);

/** TransactionResult XDR for txBAD_SEQ with zero fee charged, encoded by the pinned SDK. */
function badSeqResultXdr() {
  return new xdr.TransactionResult({
    feeCharged: 0n,
    result: xdr.TransactionResultResult.txBadSeq(),
    ext: xdr.TransactionResultExt.v0(),
  }).toXdr('base64');
}

function submitCases(transactionHash, envelopeXdr) {
  const submit = (id, response, expected) => ({
    id, operation: 'postSubmit', rule: 'unverified_relay',
    exchanges: [{ request: 'POST /transactions_async', body: { tx: envelopeXdr }, ...response }],
    expected,
  });
  return [
    submit('submit_pending', { status: 201, response: { hash: transactionHash, tx_status: 'PENDING' } }, { status: 'accepted', relayCount: 1, observedLedgerFrom: 'exact_ledger_lookup_after_relay' }),
    submit('submit_pending_without_ledger', { status: 201, response: { hash: transactionHash, tx_status: 'PENDING' }, followingLedgerLookup: { status: 503 } },
      { status: 'unknown', relayAttempted: true, neverInventsLedger: true, neverReportsRejected: true }),
    submit('submit_duplicate', { status: 200, response: { hash: transactionHash, tx_status: 'DUPLICATE' } }, { status: 'duplicate' }),
    submit('submit_error_bad_seq', { status: 400, response: { hash: transactionHash, tx_status: 'ERROR', error_result_xdr: badSeqResultXdr() } }, { status: 'rejected', resultCode: 'txBAD_SEQ', class: 'sequence' }),
    submit('submit_try_again_later', { status: 503, response: { hash: transactionHash, tx_status: 'TRY_AGAIN_LATER' } }, { status: 'unknown', relayAttempted: true, cached: false }),
    submit('submit_hash_mismatch', { status: 201, response: { hash: 'ab'.repeat(32), tx_status: 'PENDING' } }, { httpStatus: 502, code: 'STELLAR_PROVIDER_HASH_MISMATCH' }),
    submit('submit_timeout_no_failover', { timeoutSeconds: 15 }, { httpStatus: 504, code: 'STELLAR_PROVIDER_TIMEOUT', secondProviderCalled: false }),
  ];
}

function statusAndHistoryCases(transactionHash) {
  const id = ROLES.source().publicKey();
  const coverage = { fromLedger: ELDER_LEDGER, toLedger: STATUS_LEDGER, coverageLimited: true };
  return [
    {
      id: 'status_success', operation: 'postTransaction', rule: 'verified_public_endpoints',
      exchanges: [{ request: `GET /transactions/${transactionHash}`, response: txRecord({ hash: transactionHash, sourceAccount: id, sequence: NEXT_SEQUENCE }) }, root(STATUS_LEDGER)],
      expected: { status: 'success', ledger: 1000120, closeTime: closeTimeOf(1000120), feeChargedStroops: '100', coverage },
    },
    {
      id: 'status_not_found', operation: 'postTransaction', rule: 'verified_public_endpoints',
      exchanges: [{ request: `GET /transactions/${transactionHash}`, status: 404 }, root(STATUS_LEDGER)],
      expected: { status: 'not_found', coverage },
    },
    {
      id: 'coverage_from_serving_provider', operation: 'postActivity', rule: 'verified_public_endpoints',
      exchanges: [root(STATUS_LEDGER, 990000)],
      expected: { coverage: { fromLedger: 990000, toLedger: STATUS_LEDGER, coverageLimited: true }, emptyResult: 'no_activity_in_coverage' },
      note: 'Coverage is the history_elder_ledger of the Horizon that served the read. Ankr Horizon measured about 90 days and SDF about 365 days, so the same address can have different coverage depending on the provider used.',
    },
    {
      id: 'history_page_with_memos_ignores_hal_links', operation: 'postHistory', rule: 'verified_public_endpoints',
      exchanges: [{
        request: `GET /accounts/${id}/operations?join=transactions&order=desc&limit=50&include_failed=true`,
        response: {
          _links: { next: { href: `http://rpc.ankr.com/accounts/${id}/operations?cursor=1000100-1&limit=50&order=desc` } },
          records: [
            { paging_token: '1000101-1', type: 'payment', transaction: { memo_type: 'text', memo: '  deposit 7  ' } },
            { paging_token: '1000100-1', type: 'payment', transaction: { memo_type: 'text', memo_bytes: '/w==' } },
          ],
        },
      }],
      expected: {
        memos: [{ memoType: 'text', memoValue: '  deposit 7  ' }, { memoType: 'text', memoValueBase64: '/w==' }],
        nextCursor: '1000100-1',
        nextRequestBuiltFrom: 'validated_https_base_url_and_cursor',
        neverRequests: ['_links.*.href'],
      },
      note: 'Ankr Horizon returned _links with an http:// scheme and without the /http/stellar_horizon prefix. The gateway never follows HAL links.',
    },
  ];
}

export function generateHorizonOnly(writer) {
  const { transactionHash, envelopeXdr } = describeTransaction(signedCanonical('payment_xlm'));
  writer.write(backend('horizon-only'), 'exchanges.json', {
    fixtureSet: 'horizon-only',
    requirements: ['16.12', '16.41', '16.42', '19.26', '20.10', '20.11', '20.12', '26.21'],
    description:
      'Horizon-only provider exchanges (no Stellar RPC endpoint configured) for account state, sequence observation, ' +
      'destination preflight, fees, submission, status, coverage, history and sequence lookup. Sequence observations use ' +
      'the account response Latest-Ledger header and the exact GET /ledgers/{L} lookup. History and sequence lookup ' +
      'requests include failed transactions; the lookup compares only requested-source records, and a page with a ' +
      '`filler` expands as described in tools/stellar_fixtures/lib/sequence-scan.mjs. Asynchronous relay success ' +
      'is unverified: public probes only showed that the route exists (HTTP 405 on GET).',
    evidence: 'backend/docs/integrations/stellar-providers.md (2026-12-26)',
    blockers: ['B22 relay success shape', 'B24 authenticated Ankr paths'],
    cases: [...horizonReadCases(), ...submitCases(transactionHash, envelopeXdr), ...statusAndHistoryCases(transactionHash), ...horizonSequenceLookupCases()],
  });
}
