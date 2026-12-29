// The six canonical testnet intents (R26.2) and their signed SDK transactions.
import { Account, Asset, MuxedAccount, Operation } from '@stellar/stellar-sdk';
import { MAX_INT64, TX, USDC_ISSUERS } from './constants.mjs';
import { ROLES } from './keys.mjs';
import { buildTransaction, signTransaction } from './envelope.mjs';

export const TESTNET_USDC = () => new Asset('USDC', USDC_ISSUERS['stellar:testnet']);

export function stroopsToAmount(stroops) {
  const value = BigInt(stroops);
  const whole = value / 10000000n;
  const fraction = (value % 10000000n).toString().padStart(7, '0');
  return `${whole}.${fraction}`;
}

export function muxedDestination() {
  const base = ROLES.destination().publicKey();
  return new MuxedAccount(new Account(base, '0'), TX.muxedId).accountId();
}

const usdcIntentAsset = () => ({ code: 'USDC', issuer: USDC_ISSUERS['stellar:testnet'] });

/** Intent descriptions use decimal strings for every 64-bit value (R19.10). */
export function canonicalIntents() {
  const destination = ROLES.destination().publicKey();
  return [
    {
      id: 'create_account',
      intent: { type: 'create_account', destination: ROLES.newAccount().publicKey(), startingBalanceStroops: '10000000' },
      operation: () => Operation.createAccount({ destination: ROLES.newAccount().publicKey(), startingBalance: stroopsToAmount('10000000') }),
    },
    {
      id: 'payment_xlm',
      intent: { type: 'payment', destination, asset: 'native', amountStroops: '123456789' },
      operation: () => Operation.payment({ destination, asset: Asset.native(), amount: stroopsToAmount('123456789') }),
    },
    {
      id: 'payment_usdc',
      intent: { type: 'payment', destination, asset: usdcIntentAsset(), amountStroops: '50000000' },
      operation: () => Operation.payment({ destination, asset: TESTNET_USDC(), amount: stroopsToAmount('50000000') }),
    },
    {
      id: 'change_trust_add',
      intent: { type: 'change_trust', asset: usdcIntentAsset(), limitStroops: MAX_INT64.toString() },
      operation: () => Operation.changeTrust({ asset: TESTNET_USDC(), limit: stroopsToAmount(MAX_INT64) }),
    },
    {
      id: 'change_trust_remove',
      intent: { type: 'change_trust', asset: usdcIntentAsset(), limitStroops: '0' },
      operation: () => Operation.changeTrust({ asset: TESTNET_USDC(), limit: '0' }),
    },
    {
      id: 'payment_muxed',
      intent: {
        type: 'payment',
        destination: muxedDestination(),
        destinationBaseAccount: destination,
        destinationMuxedId: TX.muxedId,
        asset: 'native',
        amountStroops: '10000000',
      },
      operation: () => Operation.payment({ destination: muxedDestination(), asset: Asset.native(), amount: stroopsToAmount('10000000') }),
    },
  ];
}

/** Shared transaction parameters recorded with each envelope fixture. */
export function transactionParameters() {
  return {
    network: TX.network,
    source: ROLES.source().publicKey(),
    sourceAccountSequence: TX.sourceAccountSequence,
    transactionSequence: (BigInt(TX.sourceAccountSequence) + 1n).toString(),
    feeStroops: TX.feePerOperation,
    timeBounds: { minTime: String(TX.minTime), maxTime: String(TX.maxTime) },
    memo: { type: 'none' },
  };
}

/** Builds and signs a canonical intent with the source key. */
export function signedCanonical(id, extra = {}) {
  const entry = canonicalIntents().find((candidate) => candidate.id === id);
  if (!entry) throw new Error(`Unknown canonical intent ${id}`);
  const transaction = buildTransaction({ source: ROLES.source(), operations: [entry.operation()], ...extra });
  return signTransaction(transaction, ROLES.source());
}
