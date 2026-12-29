// Horizon-only sequence lookup exchanges. Every request includes failed transactions; only records whose
// source account is the requested account are compared. Expected results come from lib/sequence-scan.mjs.
import { ROLES } from '../keys.mjs';
import { TX } from '../constants.mjs';
import { PAGE_SIZE, MAX_PAGES, scanSequence } from '../sequence-scan.mjs';

const TARGET = BigInt(TX.sourceAccountSequence) + 1n;
const seq = (offset) => (TARGET + BigInt(offset)).toString();
const record = (hash, source, sequence, successful = true, extra = {}) => ({ hash, source_account: source, source_account_sequence: sequence, successful, ...extra });

function exchanges(accountId, pages) {
  return pages.map((page, index) => ({
    request: `GET /accounts/${accountId}/transactions?order=desc&limit=${PAGE_SIZE}&include_failed=true${index ? `&cursor=page-${index}` : ''}`,
    page,
  }));
}

function lookupCase(id, description, accountId, pages) {
  const outcome = scanSequence(pages, accountId, TARGET);
  return {
    id, operation: 'postSequenceLookup', rule: 'verified_public_endpoints', description,
    request: { accountId, sequence: TARGET.toString() },
    exchanges: exchanges(accountId, pages),
    expected: { ...outcome, requestQueryMustInclude: 'include_failed=true', neverFollows: '_links' },
  };
}

const fullFiller = (source, firstSequence, prefix) => ({
  count: PAGE_SIZE, source_account: source, successful: true, first_sequence: firstSequence, sequence_step: '-1', hash_prefix: prefix,
});

export function horizonSequenceLookupCases() {
  const me = ROLES.source().publicKey();
  const other = ROLES.destination().publicKey();
  const sponsor = ROLES.otherSigner().publicKey();
  return [
    lookupCase('sequence_lookup_found_other_hash', 'Another transaction from the same source consumed the target sequence.', me, [
      { records: [record('ee'.repeat(32), me, seq(3)), record('ef'.repeat(32), me, seq(0))] },
    ]),
    lookupCase('sequence_lookup_found_failed_transaction', 'The transaction at the target failed; it appears only because include_failed=true.', me, [
      { records: [record('fa'.repeat(32), me, seq(0), false)] },
    ]),
    lookupCase('sequence_lookup_passed_target', 'Own transactions above and below the target with no match.', me, [
      { records: [record('a1'.repeat(32), me, seq(2)), record('a2'.repeat(32), other, seq(-5)), record('a3'.repeat(32), me, seq(-1))] },
    ]),
    lookupCase('sequence_lookup_other_sources_ignored',
      'Incoming payments and a fee bump paid by the account carry other sources with lower sequences; none counts as passing the target, so the scan ends at the oldest record with no own sequence observed.', me, [
        { records: [record('b1'.repeat(32), other, seq(-10)), record('b2'.repeat(32), sponsor, seq(-20), true, { fee_account: me })] },
      ]),
    lookupCase('sequence_lookup_empty_history', 'The provider returned no transactions.', me, [{ records: [] }]),
    lookupCase('sequence_lookup_history_ended_above_target', 'History ends after own transactions that are all above the target.', me, [
      { records: [record('c1'.repeat(32), me, seq(40)), record('c2'.repeat(32), me, seq(39))] },
    ]),
    lookupCase('sequence_lookup_page_limit_incoming_only', 'Five full pages contain only incoming transactions, so scannedMinSequence stays null at the page limit.', me,
      Array.from({ length: MAX_PAGES }, (_, page) => ({ records: [], filler: fullFiller(other, seq(-1 - page * PAGE_SIZE), `d${page}`) }))),
    lookupCase('sequence_lookup_page_limit_own_above_target', 'Five full pages of own transactions, all above the target.', me,
      Array.from({ length: MAX_PAGES }, (_, page) => ({ records: [], filler: fullFiller(me, seq(5000 - page * PAGE_SIZE), `e${page}`) }))),
  ];
}
