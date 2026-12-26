// R26.1, R2.1-2.5: SEP-0005 derivation vectors, index bounds and the MetaMask cross-check record.
import { Keypair } from '@stellar/stellar-sdk';
import { mnemonicToSeed, deriveStellarSeed, stellarCoinTypeKeyHex } from '../hd.mjs';
import { SEP5 } from '../constants.mjs';
import { mobile } from '../targets.mjs';

const MAX_HARDENED_INDEX = 2147483647;

function derivedAccount(seed, index) {
  return Keypair.fromRawEd25519Seed(deriveStellarSeed(seed, index)).publicKey();
}

function sep5Vector(name) {
  const vector = SEP5[name];
  const seed = mnemonicToSeed(vector.mnemonic);
  if (seed.toString('hex') !== vector.seedHex) throw new Error(`${name}: BIP-39 seed differs from SEP-0005`);
  if (stellarCoinTypeKeyHex(seed) !== vector.coinTypeKeyHex) throw new Error(`${name}: m/44'/148' key differs`);
  const accounts = vector.accounts.map((publicKey, index) => {
    const derived = derivedAccount(seed, index);
    if (derived !== publicKey) throw new Error(`${name}[${index}]: ${derived} != published ${publicKey}`);
    return { index, path: `m/44'/148'/${index}'`, publicKey };
  });
  return {
    id: `sep0005_${name}`,
    mnemonic: vector.mnemonic,
    bip39Passphrase: '',
    bip39SeedHex: vector.seedHex,
    coinTypePath: "m/44'/148'",
    coinTypeKeyHex: vector.coinTypeKeyHex,
    accounts,
  };
}

function indexBounds() {
  const seed = mnemonicToSeed(SEP5.test1.mnemonic);
  return {
    valid: [
      { index: 0, path: "m/44'/148'/0'", publicKey: derivedAccount(seed, 0) },
      { index: MAX_HARDENED_INDEX, path: `m/44'/148'/${MAX_HARDENED_INDEX}'`, publicKey: derivedAccount(seed, MAX_HARDENED_INDEX) },
    ],
    invalid: [
      { index: -1, reason: 'negative' },
      { index: MAX_HARDENED_INDEX + 1, reason: 'not_representable_as_hardened_index' },
      { index: '1', reason: 'not_an_integer' },
      { index: 1.5, reason: 'not_an_integer' },
    ],
  };
}

export function generateDerivation(writer) {
  writer.write(mobile('derivation'), 'sep0005.json', {
    fixtureSet: 'derivation',
    requirements: ['2.1', '2.2', '2.3', '26.1', '26.3'],
    description:
      'Published SEP-0005 Test 1 and Test 2 vectors. Generation fails unless the independent node:crypto BIP-39/SLIP-0010 ' +
      'implementation and the pinned SDK both reproduce every published public key. Secret keys are never written.',
    curve: 'ed25519',
    derivation: 'SLIP-0010, hardened components only',
    vectors: [sep5Vector('test1'), sep5Vector('test2')],
  });
  writer.write(mobile('derivation'), 'index-bounds.json', {
    fixtureSet: 'derivation',
    requirements: ['2.4', '2.5'],
    description: 'Account index bounds for m/44\'/148\'/i\' using the SEP-0005 Test 1 mnemonic.',
    mnemonicRef: 'sep0005_test1',
    ...indexBounds(),
  });
  writer.write(mobile('derivation'), 'metamask-cross-check.json', {
    fixtureSet: 'derivation',
    requirements: ['26.1'],
    description:
      'Expected MetaMask Stellar Snap addresses for the SEP-0005 Test 1 mnemonic. MetaMask derives Stellar accounts at ' +
      "m/44'/148'/i' with SLIP-0010 Ed25519, so the expectation equals the SEP-0005 accounts. The live capture from a " +
      'MetaMask build has not been recorded yet; `evidence.status` stays `pending` until a reviewer records it.',
    mnemonicRef: 'sep0005_test1',
    expected: SEP5.test1.accounts.slice(0, 3).map((publicKey, index) => ({ index, publicKey })),
    evidence: { status: 'pending', metamaskVersion: null, snapVersion: null, recordedBy: null, recordedOn: null },
  });
}
