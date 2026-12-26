// Fixture key material. Secrets are derived in memory from published SEP-0005 mnemonics
// and are never written to any fixture file.
import { Keypair } from '@stellar/stellar-sdk';
import { mnemonicToSeed, deriveStellarSeed } from './hd.mjs';
import { SEP5 } from './constants.mjs';

const cache = new Map();

/** Returns the SDK keypair for SEP-0005 test vector `test` at account `index`. */
export function sep5Keypair(test, index) {
  const key = `${test}:${index}`;
  if (!cache.has(key)) {
    const seed = mnemonicToSeed(SEP5[test].mnemonic);
    cache.set(key, Keypair.fromRawEd25519Seed(deriveStellarSeed(seed, index)));
  }
  return cache.get(key);
}

/** Fixture roles. Every role maps to a public SEP-0005 account. */
export const ROLES = {
  source: () => sep5Keypair('test1', 0),
  destination: () => sep5Keypair('test1', 1),
  newAccount: () => sep5Keypair('test1', 2),
  otherSigner: () => sep5Keypair('test1', 3),
  counterfeitIssuer: () => sep5Keypair('test2', 0),
  merchant: () => sep5Keypair('test2', 1),
};
