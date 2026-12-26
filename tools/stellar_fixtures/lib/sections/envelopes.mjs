// R26.2, R26.3, R15.17-15.20: signed testnet envelopes with payload, hash and signature.
import { Keypair } from '@stellar/stellar-sdk';
import { describeTransaction, envelopeBase64, hex, parseEnvelope } from '../envelope.mjs';
import { canonicalIntents, signedCanonical, transactionParameters } from '../intents.mjs';
import { ROLES } from '../keys.mjs';
import { TX } from '../constants.mjs';
import { referenceVerify } from '../reference-verifier.mjs';
import { shared } from '../targets.mjs';

/** Asserts the signature is over the Transaction_Hash and not over the raw payload. */
function assertSignedOverHash(description) {
  const signer = Keypair.fromPublicKey(ROLES.source().publicKey());
  const [signature] = description.signatures;
  const hashBytes = Buffer.from(description.transactionHash, 'hex');
  const payloadBytes = Buffer.from(description.signaturePayloadHex, 'hex');
  const signatureBytes = Buffer.from(signature.signatureHex, 'hex');
  if (!signer.verify(hashBytes, signatureBytes)) throw new Error('signature does not verify over the hash');
  if (signer.verify(payloadBytes, signatureBytes)) throw new Error('signature unexpectedly verifies over the payload');
  if (signature.hintHex !== hex(signer.rawPublicKey().subarray(28))) throw new Error('unexpected hint');
}

/** Asserts the envelope round-trips through the SDK parser to the same hash. */
function assertRoundTrip(description) {
  const parsed = parseEnvelope(description.envelopeXdr, TX.network);
  if (hex(parsed.hash()) !== description.transactionHash) throw new Error('round-trip hash differs');
  if (envelopeBase64(parsed) !== description.envelopeXdr) throw new Error('round-trip bytes differ');
}

export function envelopeCases() {
  return canonicalIntents().map(({ id, intent }) => {
    const description = describeTransaction(signedCanonical(id));
    assertSignedOverHash(description);
    assertRoundTrip(description);
    const verdict = referenceVerify({
      network: TX.network,
      envelopeXdr: description.envelopeXdr,
      expectedTransactionHash: description.transactionHash,
      observedCloseTime: new Date((TX.maxTime - 120) * 1000).toISOString(),
    });
    if (verdict) throw new Error(`${id}: reference verifier rejected a canonical envelope (${verdict.code})`);
    return {
      id,
      intent,
      parameters: transactionParameters(),
      signer: { publicKey: ROLES.source().publicKey(), hintHex: description.signatures[0].hintHex },
      ...description,
    };
  });
}

export function generateEnvelopes(writer) {
  writer.write(shared('envelopes'), 'canonical-testnet.json', {
    fixtureSet: 'envelopes',
    requirements: ['15.17', '15.18', '15.19', '15.20', '26.2', '26.3'],
    description:
      'Six single-operation ENVELOPE_TYPE_TX envelopes under the testnet Network_Passphrase. transactionHash is ' +
      'SHA-256(signaturePayload); the Ed25519 signature is over transactionHash. The generator checks both facts, the ' +
      'decorated hint and an SDK parse round trip. Nothing here was broadcast.',
    broadcast: false,
    cases: envelopeCases(),
  });
}
