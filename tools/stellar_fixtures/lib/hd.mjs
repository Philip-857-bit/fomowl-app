// Independent BIP-39 seed and SLIP-0010 Ed25519 derivation using node:crypto only.
// This deliberately shares no code with owllet-core so fixtures are an independent reference.
import { createHmac, pbkdf2Sync } from 'node:crypto';

const HARDENED = 0x80000000;

export function mnemonicToSeed(mnemonic, passphrase = '') {
  const normalizedMnemonic = mnemonic.normalize('NFKD');
  const salt = ('mnemonic' + passphrase).normalize('NFKD');
  return pbkdf2Sync(normalizedMnemonic, salt, 2048, 64, 'sha512');
}

function split(digest) {
  return { key: digest.subarray(0, 32), chainCode: digest.subarray(32, 64) };
}

export function slip10Master(seed) {
  return split(createHmac('sha512', 'ed25519 seed').update(seed).digest());
}

export function slip10Child(parent, index) {
  if (index < HARDENED) {
    throw new Error('SLIP-0010 Ed25519 supports hardened children only');
  }
  const data = Buffer.alloc(37);
  parent.key.copy(data, 1);
  data.writeUInt32BE(index, 33);
  return split(createHmac('sha512', parent.chainCode).update(data).digest());
}

/** Derives the 32-byte Ed25519 seed at m/44'/148'/index'. */
export function deriveStellarSeed(seed, index) {
  if (!Number.isInteger(index) || index < 0 || index >= HARDENED) {
    throw new Error(`Invalid account index ${index}`);
  }
  let node = slip10Master(seed);
  for (const component of [44, 148, index]) {
    node = slip10Child(node, component + HARDENED);
  }
  return Buffer.from(node.key);
}

/** Returns the m/44'/148' key in hex, which SEP-0005 publishes for each test. */
export function stellarCoinTypeKeyHex(seed) {
  let node = slip10Master(seed);
  for (const component of [44, 148]) {
    node = slip10Child(node, component + HARDENED);
  }
  return node.key.toString('hex');
}
