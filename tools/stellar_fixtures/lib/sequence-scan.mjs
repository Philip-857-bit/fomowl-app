// Reference model of the bounded Horizon sequence lookup (contract 1.0.0-draft.3, design "Sequence lookup").
// Pages are scanned newest first. Only records whose `source_account` is the requested account are
// compared; failed transactions are included. It is a fixture oracle, not production code.

export const PAGE_SIZE = 200;
export const MAX_PAGES = 5;

/**
 * A page is { records, filler? }. `filler` appends `count` generated records after the explicit ones:
 * record k (0-based) has hash `hash_prefix` + k as 64 hex digits, `source_account`, `successful`, and
 * `source_account_sequence` = `first_sequence` + k * `sequence_step`. A page with fewer than PAGE_SIZE
 * records is the oldest page.
 */
export function expandPage(page) {
  const records = [...page.records];
  const filler = page.filler;
  if (filler) {
    for (let k = 0; k < filler.count; k += 1) {
      records.push({
        hash: (filler.hash_prefix + k.toString(16)).padStart(64, '0').slice(-64),
        source_account: filler.source_account,
        source_account_sequence: (BigInt(filler.first_sequence) + BigInt(k) * BigInt(filler.sequence_step)).toString(),
        successful: filler.successful,
      });
    }
  }
  return records;
}

function found(record, pagesScanned) {
  return {
    result: 'found',
    transaction: { transactionHash: record.hash, sourceAccount: record.source_account, sourceAccountSequence: record.source_account_sequence, successful: record.successful },
    pagesScanned,
  };
}

function notFound(scanStop, min, pagesScanned) {
  return { result: 'not_found_in_coverage', scanStop, scanExhausted: scanStop === 'page_limit', scannedMinSequence: min === null ? null : min.toString(), pagesScanned };
}

export function scanSequence(pages, accountId, sequence) {
  const target = BigInt(sequence);
  let min = null;
  for (let index = 0; index < Math.min(pages.length, MAX_PAGES); index += 1) {
    const records = expandPage(pages[index]);
    if (records.length > PAGE_SIZE) throw new Error('page larger than PAGE_SIZE');
    for (const record of records) {
      if (record.source_account !== accountId) continue;
      const value = BigInt(record.source_account_sequence);
      if (value === target) return found(record, index + 1);
      if (min === null || value < min) min = value;
      if (value < target) return notFound('passed_target', min, index + 1);
    }
    if (records.length < PAGE_SIZE) return notFound('oldest_record_reached', min, index + 1);
  }
  if (pages.length < MAX_PAGES) throw new Error('fixture must end with a short page or reach the page limit');
  return notFound('page_limit', min, MAX_PAGES);
}
