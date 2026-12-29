// Builds deterministic testnet envelopes with the pinned SDK and describes them as fixtures.
// @stellar/stellar-sdk 17 exposes generated XDR classes: values encode with `toXdr(format)` and decode with
// `fromXdr(input, format)`; struct fields are properties.
import { Account, TransactionBuilder, Transaction, xdr, hash } from '@stellar/stellar-sdk';
import { PASSPHRASES, TX } from './constants.mjs';

const hex = (bytes) => Buffer.from(bytes).toString('hex');

/** Builds an unsigned transaction with the shared deterministic parameters. */
export function buildTransaction({ source, operations, memo, network = TX.network, overrides = {} }) {
  const account = new Account(source.publicKey(), overrides.sourceAccountSequence ?? TX.sourceAccountSequence);
  const builder = new TransactionBuilder(account, {
    fee: overrides.feePerOperation ?? TX.feePerOperation,
    networkPassphrase: PASSPHRASES[network],
    timebounds: { minTime: overrides.minTime ?? TX.minTime, maxTime: overrides.maxTime ?? TX.maxTime },
    ...(overrides.ledgerbounds ? { ledgerbounds: overrides.ledgerbounds } : {}),
    ...(overrides.minAccountSequence ? { minAccountSequence: overrides.minAccountSequence } : {}),
    ...(overrides.extraSigners ? { extraSigners: overrides.extraSigners } : {}),
  });
  for (const operation of operations) builder.addOperation(operation);
  if (memo) builder.addMemo(memo);
  return builder.build();
}

/** Signs over the Transaction_Hash with the SDK (the correct construction). */
export function signTransaction(transaction, keypair) {
  transaction.sign(keypair);
  return transaction;
}

/** Re-parses an envelope so fixtures describe exactly the bytes that would be relayed. */
export function parseEnvelope(envelopeXdr, network) {
  return new Transaction(envelopeXdr, PASSPHRASES[network]);
}

export function envelopeBase64(transaction) {
  return transaction.toEnvelope().toXdr('base64');
}

export function describeSignatures(decoratedSignatures) {
  return decoratedSignatures.map((signature) => {
    const { hint, signature: bytes } = signature.toJSON();
    return { hintHex: hint, signatureHex: bytes };
  });
}

/** Adds a DecoratedSignature with an explicit hint and signature (for negative fixtures). */
export function addRawSignature(transaction, hintBytes, signatureBytes) {
  transaction.addDecoratedSignature(new xdr.DecoratedSignature({ hint: Uint8Array.from(hintBytes), signature: Uint8Array.from(signatureBytes) }));
  return transaction;
}

/** Records the Signature_Payload, Transaction_Hash, envelope XDR and signatures. */
export function describeTransaction(transaction, network = TX.network) {
  const payload = Buffer.from(transaction.signatureBase());
  const transactionHash = hex(hash(payload));
  if (transactionHash !== hex(transaction.hash())) {
    throw new Error('SDK hash differs from sha256(Signature_Payload)');
  }
  return {
    network,
    networkPassphrase: PASSPHRASES[network],
    networkIdHex: hex(hash(Buffer.from(PASSPHRASES[network], 'utf8'))),
    signaturePayloadHex: payload.toString('hex'),
    transactionHash,
    envelopeXdr: envelopeBase64(transaction),
    signatures: describeSignatures(transaction.signatures),
  };
}

/** Decodes any TransactionEnvelope and returns its variant name. */
export function envelopeType(base64) {
  return xdr.TransactionEnvelope.fromXdr(base64, 'base64').type;
}

/**
 * Re-encodes a v1 envelope with an Ed25519 source and PRECOND_TIME as ENVELOPE_TYPE_TX_V0.
 * The two layouts differ only in the leading envelope type and the MuxedAccount type tag; the
 * PRECOND_TIME tag and the optional-TimeBounds presence flag are both 1.
 */
export function toV0EnvelopeBase64(transaction) {
  const v1 = Buffer.from(transaction.toEnvelope().toXdr('raw'));
  if (v1.readInt32BE(0) !== 2 || v1.readInt32BE(4) !== 0) throw new Error('expected ENVELOPE_TYPE_TX with an Ed25519 source');
  const v0 = Buffer.concat([Buffer.alloc(4), v1.subarray(8)]).toString('base64');
  if (envelopeType(v0) !== 'envelopeTypeTxV0') throw new Error('v0 re-encoding failed');
  return v0;
}

export function sha256Hex(bytes) {
  return hex(hash(bytes));
}

export { hex };
