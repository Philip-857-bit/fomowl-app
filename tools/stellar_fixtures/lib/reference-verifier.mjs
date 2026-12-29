// Independent reference of the gateway envelope checks (design "Envelope verification"), built on the
// pinned SDK. The generator uses it to prove every negative-network fixture fails with its declared code
// and every canonical envelope passes. It is a fixture oracle, not production code.
import { Keypair, Transaction, xdr } from '@stellar/stellar-sdk';
import { PASSPHRASES } from './constants.mjs';

const MAX_BASE64 = 8192;
const MAX_DECODED = 6144;
const MAX_VALIDITY_SECONDS = 300;
const SUPPORTED_OPERATIONS = new Set(['createAccount', 'payment', 'changeTrust']);
const hex = (bytes) => Buffer.from(bytes).toString('hex');

function shapeReason(transaction, observedCloseTime) {
  if (transaction.operations.length !== 1) return 'operation_count_not_one';
  const [operation] = transaction.operations;
  if (operation.source !== undefined) return 'operation_source_set';
  if (!SUPPORTED_OPERATIONS.has(operation.type)) return 'operation_type_unsupported';
  if (!transaction.source.startsWith('G')) return 'source_not_ed25519';
  const v2 = transaction.ledgerBounds || transaction.minAccountSequence !== undefined
    || (transaction.extraSigners?.length ?? 0) > 0 || Number(transaction.minAccountSequenceAge ?? 0) > 0
    || Number(transaction.minAccountSequenceLedgerGap ?? 0) > 0;
  if (v2) return 'precondition_unsupported';
  const maxTime = Number(transaction.timeBounds?.maxTime ?? 0);
  if (maxTime === 0) return 'max_time_not_finite';
  if (observedCloseTime && maxTime - Date.parse(observedCloseTime) / 1000 > MAX_VALIDITY_SECONDS) {
    return 'validity_window_exceeds_maximum';
  }
  return null;
}

const reject = (code, reason) => ({ code, reason });

/** Returns null when the submission passes, otherwise { code, reason }. */
export function referenceVerify({ network, envelopeXdr, expectedTransactionHash, observedCloseTime }) {
  if (envelopeXdr.length > MAX_BASE64) return reject('STELLAR_PAYLOAD_TOO_LARGE', 'envelope_base64_too_large');
  const bytes = Buffer.from(envelopeXdr, 'base64');
  if (bytes.length > MAX_DECODED) return reject('STELLAR_UNSUPPORTED_ENVELOPE', 'decoded_envelope_too_large');
  let envelope;
  try {
    envelope = xdr.TransactionEnvelope.fromXdr(bytes);
  } catch {
    return reject('STELLAR_UNSUPPORTED_ENVELOPE', 'decode_failed');
  }
  if (Buffer.from(envelope.toXdr('raw')).length !== bytes.length) return reject('STELLAR_UNSUPPORTED_ENVELOPE', 'decode_trailing_bytes');
  if (envelope.type !== 'envelopeTypeTx') return reject('STELLAR_UNSUPPORTED_ENVELOPE', 'envelope_type_unsupported');
  const transaction = new Transaction(envelopeXdr, PASSPHRASES[network]);
  const shape = shapeReason(transaction, observedCloseTime);
  if (shape) return reject('STELLAR_UNSUPPORTED_ENVELOPE', shape);
  const transactionHash = Buffer.from(transaction.hash());
  if (hex(transactionHash) !== expectedTransactionHash) return reject('STELLAR_HASH_MISMATCH', 'expected_hash_differs');
  const signer = Keypair.fromPublicKey(transaction.source);
  const hint = hex(signer.rawPublicKey().subarray(28));
  const verified = transaction.signatures.some((signature) => {
    const { hint: signatureHint, signature: signatureHex } = signature.toJSON();
    return signatureHint === hint && signer.verify(transactionHash, Buffer.from(signatureHex, 'hex'));
  });
  return verified ? null : reject('STELLAR_WRONG_NETWORK_SIGNATURE', 'no_verifying_signature');
}
