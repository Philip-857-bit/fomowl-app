// R26.9, R1.9, R1.10, R15.2-15.3, R16.22, R19.13: envelopes every verifier must reject.
import { Account, Asset, MuxedAccount, Operation, TransactionBuilder } from '@stellar/stellar-sdk';
import {
  addRawSignature, buildTransaction, describeTransaction, envelopeBase64, envelopeType, hex, sha256Hex, signTransaction, toV0EnvelopeBase64,
} from '../envelope.mjs';
import { signedCanonical, stroopsToAmount, TESTNET_USDC } from '../intents.mjs';
import { ROLES } from '../keys.mjs';
import { PASSPHRASES, TX } from '../constants.mjs';
import { referenceVerify } from '../reference-verifier.mjs';
import { shared } from '../targets.mjs';

const source = () => ROLES.source();
const payXlm = (extra = {}) =>
  Operation.payment({ destination: ROLES.destination().publicKey(), asset: Asset.native(), amount: '12.3456789', ...extra });

function rejectCase(id, envelope, { expectedTransactionHash, core, gateway, note, intent }) {
  return {
    id,
    ...(note ? { note } : {}),
    ...(intent ? { intent } : {}),
    submitRequest: { network: TX.network, expectedTransactionHash, envelopeXdr: envelope.envelopeXdr },
    evidence: envelope,
    expected: { coreVerifier: core, gateway },
  };
}

const unsupported = (reason) => ({ httpStatus: 400, code: 'STELLAR_UNSUPPORTED_ENVELOPE', reason });
const noValidSignature = (reason) => ({ httpStatus: 400, code: 'STELLAR_WRONG_NETWORK_SIGNATURE', reason });

function signedWith(operations, overrides) {
  return signTransaction(buildTransaction({ source: source(), operations, overrides }), source());
}

/** Signs `bytes` with the source key but decorates the signature with `hintSigner`'s hint. */
function decorated(transaction, hintSigner, bytes) {
  return addRawSignature(transaction, hintSigner.rawPublicKey().subarray(28), source().sign(Buffer.from(bytes)));
}

function wrongNetworkCases() {
  const pubnetSigned = signedCanonical('payment_xlm', { network: 'stellar:pubnet' });
  const pubnet = describeTransaction(pubnetSigned, 'stellar:pubnet');
  const testnetHash = describeTransaction(signedCanonical('payment_xlm')).transactionHash;
  const correct = describeTransaction(signedCanonical('payment_xlm'));
  const unsignedForPayload = buildTransaction({ source: source(), operations: [payXlm()] });
  const payloadSigned = describeTransaction(decorated(unsignedForPayload, source(), unsignedForPayload.signatureBase()));
  const unsignedForHint = buildTransaction({ source: source(), operations: [payXlm()] });
  const wrongHint = describeTransaction(decorated(unsignedForHint, ROLES.otherSigner(), unsignedForHint.hash()));
  return [
    rejectCase('wrong_network_signature', pubnet, {
      expectedTransactionHash: testnetHash,
      note: 'Signed under the pubnet passphrase and relayed on the testnet route. The route recomputes the testnet hash, so the hash check passes and no signature verifies.',
      core: 'reject:network_mismatch',
      gateway: noValidSignature('signature_not_valid_for_route_network_id'),
    }),
    rejectCase('hash_from_envelope_bytes', correct, {
      expectedTransactionHash: sha256Hex(Buffer.from(correct.envelopeXdr, 'base64')),
      note: 'expectedTransactionHash is SHA-256 of the envelope XDR instead of SHA-256 of the Signature_Payload.',
      core: 'reject:hash_mismatch',
      gateway: { httpStatus: 400, code: 'STELLAR_HASH_MISMATCH', reason: 'expected_hash_differs_from_signature_payload_hash' },
    }),
    rejectCase('signature_over_raw_payload', payloadSigned, {
      expectedTransactionHash: payloadSigned.transactionHash,
      note: 'Ed25519 signature over the raw Signature_Payload bytes instead of the 32-byte Transaction_Hash.',
      core: 'reject:signature_invalid',
      gateway: noValidSignature('signature_not_over_transaction_hash'),
    }),
    rejectCase('wrong_decorated_hint', wrongHint, {
      expectedTransactionHash: wrongHint.transactionHash,
      note: 'Valid signature over the hash with the hint of a different key, so no hint matches the source master key.',
      core: 'reject:hint_mismatch',
      gateway: noValidSignature('no_signature_hint_matches_authorized_signer'),
    }),
  ];
}

function intentMismatchCases() {
  const altered = describeTransaction(
    signedWith([Operation.changeTrust({ asset: TESTNET_USDC(), limit: stroopsToAmount('1000') })]),
  );
  return [
    rejectCase('altered_trustline_limit', altered, {
      expectedTransactionHash: altered.transactionHash,
      intent: { type: 'change_trust', asset: { code: 'USDC', issuer: TESTNET_USDC().getIssuer() }, limitStroops: '9223372036854775807' },
      note: 'The envelope limit (1000 stroops) differs from the confirmed intent. Only the core verifier knows the intent; the gateway sees a structurally valid envelope.',
      core: 'reject:intent_mismatch',
      gateway: { httpStatus: null, code: null, reason: 'structurally_valid_gateway_cannot_see_intent' },
    }),
  ];
}

function shapeCases() {
  const one = (id, transaction, reason, note) => {
    const description = describeTransaction(transaction);
    return rejectCase(id, description, {
      expectedTransactionHash: description.transactionHash,
      note,
      core: `reject:${reason}`,
      gateway: unsupported(reason),
    });
  };
  const muxedSource = new MuxedAccount(new Account(source().publicKey(), TX.sourceAccountSequence), '7');
  const muxedSourceTx = new TransactionBuilder(muxedSource, {
    fee: TX.feePerOperation,
    networkPassphrase: PASSPHRASES[TX.network],
    timebounds: { minTime: TX.minTime, maxTime: TX.maxTime },
  }).addOperation(payXlm()).build();
  signTransaction(muxedSourceTx, source());
  return [
    one('extra_operation', signedWith([payXlm(), payXlm()]), 'operation_count_not_one', 'Two operations.'),
    one('operation_source_override', signedWith([payXlm({ source: ROLES.otherSigner().publicKey() })]), 'operation_source_set', 'Operation source differs from the transaction source.'),
    one('unsupported_operation_type', signedWith([Operation.manageData({ name: 'owllet', value: 'x' })]), 'operation_type_unsupported', 'ManageData is outside CreateAccount, Payment and ChangeTrust.'),
    one('ledger_bounds_precondition', signedWith([payXlm()], { ledgerbounds: { minLedger: 0, maxLedger: 100 } }), 'precondition_unsupported', 'PRECOND_V2 with ledger bounds.'),
    one('min_sequence_precondition', signedWith([payXlm()], { minAccountSequence: '1' }), 'precondition_unsupported', 'PRECOND_V2 with minSeqNum.'),
    one('extra_signers_precondition', signedWith([payXlm()], { extraSigners: [ROLES.otherSigner().publicKey()] }), 'precondition_unsupported', 'PRECOND_V2 with extra signers.'),
    one('missing_max_time', signedWith([payXlm()], { maxTime: 0 }), 'max_time_not_finite', 'maxTime 0 means no upper bound.'),
    one('muxed_transaction_source', muxedSourceTx, 'source_not_ed25519', 'M_Address transaction source (R13.10).'),
  ];
}

function envelopeTypeCases() {
  const signed = signedCanonical('payment_xlm');
  const base = describeTransaction(signed);
  const v0Xdr = toV0EnvelopeBase64(signed);
  const feeBump = TransactionBuilder.buildFeeBumpTransaction(source(), '200', signedCanonical('payment_xlm'), PASSPHRASES[TX.network]);
  feeBump.sign(source());
  const feeBumpXdr = envelopeBase64(feeBump);
  if (envelopeType(feeBumpXdr) !== 'envelopeTypeTxFeeBump') throw new Error('expected a fee-bump envelope');
  const trailing = Buffer.concat([Buffer.from(base.envelopeXdr, 'base64'), Buffer.alloc(4)]).toString('base64');
  const window = describeTransaction(signedWith([payXlm()]));
  return [
    rejectCase('envelope_type_v0', { ...base, envelopeXdr: v0Xdr, signatures: base.signatures }, {
      expectedTransactionHash: base.transactionHash,
      note: 'ENVELOPE_TYPE_TX_V0 carrying the same transaction and signature.',
      core: 'reject:envelope_type_unsupported',
      gateway: unsupported('envelope_type_unsupported'),
    }),
    rejectCase('envelope_type_fee_bump', { envelopeXdr: feeBumpXdr, transactionHash: hex(feeBump.hash()) }, {
      expectedTransactionHash: hex(feeBump.hash()),
      note: 'ENVELOPE_TYPE_TX_FEE_BUMP wrapping a valid inner transaction.',
      core: 'reject:envelope_type_unsupported',
      gateway: unsupported('envelope_type_unsupported'),
    }),
    rejectCase('trailing_bytes', { ...base, envelopeXdr: trailing }, {
      expectedTransactionHash: base.transactionHash,
      note: 'A valid envelope followed by four zero bytes.',
      core: 'reject:decode_trailing_bytes',
      gateway: unsupported('decode_trailing_bytes'),
    }),
    {
      ...rejectCase('validity_window_exceeds_maximum', window, {
        expectedTransactionHash: window.transactionHash,
        note: 'maxTime is 301 s after the gateway-observed ledger close time; the maximum Validity_Window is 300 s.',
        core: 'reject:validity_window_exceeds_maximum',
        gateway: unsupported('validity_window_exceeds_maximum'),
      }),
      observedLedgerCloseTime: new Date((TX.maxTime - 301) * 1000).toISOString(),
    },
  ];
}

/** Fails generation unless the reference verifier returns exactly the declared gateway code. */
function assertReferenceVerdicts(cases) {
  for (const testCase of cases) {
    const verdict = referenceVerify({ ...testCase.submitRequest, observedCloseTime: testCase.observedLedgerCloseTime });
    const expected = testCase.expected.gateway.code;
    if ((verdict?.code ?? null) !== expected) {
      throw new Error(`${testCase.id}: reference verifier returned ${verdict?.code ?? 'pass'}, fixture declares ${expected ?? 'pass'}`);
    }
  }
  return cases;
}

export function generateNegativeNetwork(writer) {
  writer.write(shared('negative-network'), 'rejections.json', {
    fixtureSet: 'negative-network',
    requirements: ['1.9', '1.10', '15.2', '15.3', '15.11', '16.22', '19.13', '26.9'],
    description:
      'Envelopes and submit requests that must be rejected. `expected.coreVerifier` is the Stellar_Core verdict; ' +
      '`expected.gateway` is the /submit error when the gateway can detect the defect. Check order in the gateway is ' +
      'size, decode, envelope type, shape, hash, signature (design "Envelope verification").',
    broadcast: false,
    independentCheck: 'Every gateway code was reproduced by tools/stellar_fixtures/lib/reference-verifier.mjs at generation time.',
    cases: assertReferenceVerdicts([...wrongNetworkCases(), ...intentMismatchCases(), ...shapeCases(), ...envelopeTypeCases()]),
  });
}
