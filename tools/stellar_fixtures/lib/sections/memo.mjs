// R26.4, R26.11, R11, R12, R13.6: memo encoding vectors and memo preflight scenarios.
import { Asset, Memo, Operation } from '@stellar/stellar-sdk';
import { buildTransaction, describeTransaction, signTransaction } from '../envelope.mjs';
import { muxedDestination } from '../intents.mjs';
import { ROLES } from '../keys.mjs';
import { mobile } from '../targets.mjs';

const HEX64 = '3f'.repeat(31) + 'Ab';

function sdkMemo(type, value) {
  if (type === 'text') return Memo.text(value);
  if (type === 'id') return Memo.id(value);
  if (type === 'hash') return Memo.hash(value.toLowerCase());
  return Memo.return(value.toLowerCase());
}

function displayFor(type, value) {
  if (type === 'id') return BigInt(value).toString();
  if (type === 'hash' || type === 'return') return value.toLowerCase();
  return value;
}

function valid(id, type, value, note) {
  const memo = sdkMemo(type, value);
  const source = ROLES.source();
  const payment = Operation.payment({ destination: ROLES.destination().publicKey(), asset: Asset.native(), amount: '1.0000000' });
  const transaction = signTransaction(buildTransaction({ source, operations: [payment], memo }), source);
  const { transactionHash, envelopeXdr } = describeTransaction(transaction);
  return {
    id,
    input: { type, value },
    ...(type === 'text' ? { utf8Bytes: Buffer.byteLength(value, 'utf8') } : {}),
    valid: true,
    displayValue: displayFor(type, value),
    memoXdrBase64: memo.toXDRObject().toXdr('base64'),
    paymentEnvelope: { transactionHash, envelopeXdr },
    ...(note ? { note } : {}),
  };
}

/** Records an invalid memo and confirms the independent SDK also refuses to encode it. */
function invalid(id, type, value, reason) {
  let sdkRejects = false;
  try {
    sdkMemo(type, value);
  } catch {
    sdkRejects = true;
  }
  const appOnlyRule = !sdkRejects;
  return { id, input: { type, value }, valid: false, reason, ...(appOnlyRule ? { owlletRuleStricterThanSdk: true } : {}) };
}

function memoVectors() {
  return [
    valid('text_28_bytes', 'text', 'a'.repeat(28)),
    invalid('text_29_bytes', 'text', 'a'.repeat(29), 'text_exceeds_28_bytes'),
    valid('text_multibyte_28_bytes', 'text', '€'.repeat(9) + 'a', 'Nine 3-byte euro signs plus one ASCII byte.'),
    invalid('text_multibyte_29_bytes', 'text', '€'.repeat(9) + 'ab', 'text_exceeds_28_bytes'),
    valid('text_emoji_28_bytes', 'text', '🦉'.repeat(7), 'Seven 4-byte code points.'),
    valid('text_untrimmed_whitespace', 'text', '  deposit 7  ', 'Leading and trailing spaces are preserved and shown visibly.'),
    valid('text_nfc', 'text', 'caf\u00e9', 'Precomposed e-acute (2 bytes).'),
    valid('text_nfd', 'text', 'cafe\u0301', 'Decomposed e plus combining acute (3 bytes); no normalization, so the encoding differs from text_nfc.'),
    valid('text_empty', 'text', '', 'Valid encoding, but blocked when the destination requires a memo (R12.3).'),
    valid('text_00042', 'text', '00042', 'Distinct from id 42 (R11.10).'),
    valid('id_42', 'id', '42'),
    valid('id_0', 'id', '0', 'Distinct from memo none (R11.9).'),
    valid('id_leading_zeros', 'id', '00042', 'Parsed as 42 and displayed without leading zeros (R11.13).'),
    valid('id_u64_max', 'id', '18446744073709551615'),
    invalid('id_u64_max_plus_one', 'id', '18446744073709551616', 'id_out_of_range'),
    invalid('id_empty', 'id', '', 'id_not_decimal'),
    invalid('id_negative', 'id', '-1', 'id_not_decimal'),
    invalid('id_plus_sign', 'id', '+1', 'id_not_decimal'),
    invalid('id_whitespace', 'id', ' 42', 'id_not_decimal'),
    invalid('id_fraction', 'id', '42.0', 'id_not_decimal'),
    invalid('id_hex', 'id', '0x2a', 'id_not_decimal'),
    invalid('id_exponent', 'id', '1e3', 'id_not_decimal'),
    invalid('hash_63_chars', 'hash', HEX64.slice(1), 'hash_not_64_hex'),
    valid('hash_64_chars_mixed_case', 'hash', HEX64, 'Case-insensitive input, lowercase display (R11.11, R11.13).'),
    invalid('hash_65_chars', 'hash', HEX64 + 'a', 'hash_not_64_hex'),
    invalid('hash_non_hex', 'hash', 'g' + HEX64.slice(1), 'hash_not_64_hex'),
    invalid('return_63_chars', 'return', HEX64.slice(1), 'hash_not_64_hex'),
    valid('return_64_chars_mixed_case', 'return', HEX64),
    invalid('return_65_chars', 'return', HEX64 + 'a', 'hash_not_64_hex'),
  ];
}

function preflightScenarios() {
  const g = ROLES.destination().publicKey();
  const m = muxedDestination();
  const muxedWithMemo = (source) => ({
    id: `muxed_with_memo_from_${source}`,
    inputs: [{ source, destination: m, memo: { type: 'id', value: '7' } }],
    expected: { decision: 'reject', reason: 'muxed_destination_with_memo', explanation: 'owllet_safety_policy' },
  });
  return [
    {
      id: 'qr_and_manual_memo_conflict',
      inputs: [
        { source: 'qr', destination: g, memo: { type: 'text', value: 'A1' } },
        { source: 'manual', destination: g, memo: { type: 'text', value: 'A2' } },
      ],
      expected: { decision: 'stop', reason: 'memo_conflict_requires_explicit_choice' },
    },
    {
      id: 'qr_and_manual_memo_type_conflict',
      inputs: [
        { source: 'qr', destination: g, memo: { type: 'text', value: '42' } },
        { source: 'manual', destination: g, memo: { type: 'id', value: '42' } },
      ],
      expected: { decision: 'stop', reason: 'memo_conflict_requires_explicit_choice' },
    },
    ...['qr', 'payment_request', 'provider_instruction', 'manual'].map(muxedWithMemo),
    {
      id: 'memo_required_flag_changes_before_signing',
      steps: [
        { event: 'destination_preflight', destination: g, memoRequired: 'not_set', memo: { type: 'none' } },
        { event: 'user_acknowledges_memo_warning' },
        { event: 'pre_sign_refresh', memoRequired: 'required' },
      ],
      expected: { decision: 'block', reason: 'memo_required', requiresNewConfirmation: true },
    },
    {
      id: 'send_blocked_after_failed_refresh',
      steps: [
        { event: 'destination_preflight', destination: g, memoRequired: 'not_set', memo: { type: 'text', value: 'A1' } },
        { event: 'pre_sign_refresh', result: 'unavailable' },
      ],
      expected: { decision: 'block', reason: 'memo_required_status_unavailable' },
    },
    {
      id: 'memo_required_status_stale',
      steps: [{ event: 'destination_preflight', destination: g, memoRequired: 'not_set', ageSeconds: 31, freshnessLimitSeconds: 30 }],
      expected: { decision: 'block', reason: 'memo_required_status_stale' },
    },
    ...[
      ['required', { type: 'none' }, 'block', 'memo_required'],
      ['required', { type: 'text', value: '' }, 'block', 'memo_required_empty_text'],
      ['required', { type: 'id', value: '0' }, 'allow', null],
      ['not_set', { type: 'none' }, 'warn_and_acknowledge', 'exchanges_often_require_memo'],
      ['not_set', { type: 'text', value: 'A1' }, 'allow', null],
    ].map(([flag, memo, decision, reason], index) => ({
      id: `sep0029_matrix_${index + 1}`,
      steps: [{ event: 'destination_preflight', destination: g, memoRequired: flag, memo }],
      expected: { decision, ...(reason ? { reason } : {}) },
    })),
    {
      id: 'sep0029_skipped_for_muxed',
      steps: [{ event: 'destination_preflight', destination: m, memoRequired: 'not_checked_muxed', memo: { type: 'none' } }],
      expected: { decision: 'allow' },
    },
  ];
}

export function generateMemo(writer) {
  writer.write(mobile('memo'), 'encoding.json', {
    fixtureSet: 'memo',
    requirements: ['11.1', '11.3', '11.4', '11.5', '11.6', '11.7', '11.8', '11.9', '11.10', '11.11', '11.12', '11.13', '11.17', '11.18', '26.3', '26.4'],
    description:
      'Memo vectors encoded by the pinned SDK. Valid vectors include the XDR Memo and a signed testnet payment carrying it. ' +
      'Invalid vectors record whether the SDK also rejects them; `owlletRuleStricterThanSdk` marks Owllet rules the SDK does not enforce.',
    cases: memoVectors(),
  });
  writer.write(mobile('memo'), 'preflight.json', {
    fixtureSet: 'memo',
    requirements: ['11.14', '11.15', '12.2', '12.3', '12.4', '12.5', '12.6', '12.8', '13.6', '13.7', '26.11'],
    description: 'Memo source conflicts, M_Address plus memo from every input source and SEP-0029 decisions.',
    cases: preflightScenarios(),
  });
}
