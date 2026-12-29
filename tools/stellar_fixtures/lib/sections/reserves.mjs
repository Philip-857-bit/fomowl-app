// R26.5, R5, R9: minimum balance, Spendable_XLM and receive capacity in integer stroops.
import { BASE_RESERVE_STROOPS, MAX_INT64 } from '../constants.mjs';
import { mobile } from '../targets.mjs';

const XLM = 10000000n;
const FEE = 100n;

function minimumBalance({ numSubentries, numSponsoring, numSponsored }) {
  return (2n + BigInt(numSubentries) + BigInt(numSponsoring) - BigInt(numSponsored)) * BASE_RESERVE_STROOPS;
}

function spendable(account) {
  const value = BigInt(account.balanceStroops) - minimumBalance(account) - BigInt(account.sellingLiabilitiesStroops);
  return value > 0n ? value : 0n;
}

function accountCase(id, account, extra = {}) {
  const min = minimumBalance(account);
  return {
    id,
    baseReserveStroops: BASE_RESERVE_STROOPS.toString(),
    account,
    expected: { minimumBalanceStroops: min.toString(), spendableXlmStroops: spendable(account).toString(), ...extra },
  };
}

const plain = (balance, overrides = {}) => ({
  balanceStroops: balance.toString(),
  numSubentries: 0,
  numSponsoring: 0,
  numSponsored: 0,
  sellingLiabilitiesStroops: '0',
  buyingLiabilitiesStroops: '0',
  ...overrides,
});

function cases() {
  const reserveOnly = plain(2n * BASE_RESERVE_STROOPS);
  return [
    {
      id: 'xlm_only_activation',
      baseReserveStroops: BASE_RESERVE_STROOPS.toString(),
      operation: 'create_account',
      expected: { minimumStartingBalanceStroops: (2n * BASE_RESERVE_STROOPS).toString(), belowMinimumDecision: 'block' },
      note: 'CreateAccount needs a fresh Base_Reserve (R5.8, R9.5); a starting balance below 2 x Base_Reserve is blocked.',
    },
    accountCase('zero_spendable_xlm', reserveOnly, { sendXlmDecision: 'block', reason: 'fee_exceeds_spendable' }),
    {
      ...accountCase('reserve_only_account_receives_xlm', plain(2n * BASE_RESERVE_STROOPS + 5n * XLM)),
      before: { balanceStroops: reserveOnly.balanceStroops, spendableXlmStroops: '0' },
      received: (5n * XLM).toString(),
    },
    accountCase('trustline_add_requires_reserve', plain(2n * BASE_RESERVE_STROOPS + BASE_RESERVE_STROOPS + FEE), {
      afterAddMinimumBalanceStroops: (3n * BASE_RESERVE_STROOPS).toString(),
      requiredSpendableStroops: (BASE_RESERVE_STROOPS + FEE).toString(),
      addTrustlineDecision: 'allow',
    }),
    accountCase('trustline_add_insufficient_reserve', plain(2n * BASE_RESERVE_STROOPS + BASE_RESERVE_STROOPS), {
      requiredSpendableStroops: (BASE_RESERVE_STROOPS + FEE).toString(),
      addTrustlineDecision: 'block',
      reason: 'reserve_and_fee_exceed_spendable',
    }),
    accountCase('trustline_remove_releases_reserve', plain(3n * BASE_RESERVE_STROOPS + XLM, { numSubentries: 1 }), {
      trustline: { balanceStroops: '0', buyingLiabilitiesStroops: '0', sellingLiabilitiesStroops: '0' },
      afterRemoveMinimumBalanceStroops: (2n * BASE_RESERVE_STROOPS).toString(),
      removeTrustlineDecision: 'allow',
    }),
    accountCase('trustline_remove_blocked_by_balance', plain(3n * BASE_RESERVE_STROOPS + XLM, { numSubentries: 1 }), {
      trustline: { balanceStroops: '1', buyingLiabilitiesStroops: '0', sellingLiabilitiesStroops: '0' },
      removeTrustlineDecision: 'block',
      reason: 'trustline_balance_not_zero',
    }),
    accountCase('trustline_remove_blocked_by_liabilities', plain(3n * BASE_RESERVE_STROOPS + XLM, { numSubentries: 1 }), {
      trustline: { balanceStroops: '0', buyingLiabilitiesStroops: '10', sellingLiabilitiesStroops: '0' },
      removeTrustlineDecision: 'block',
      reason: 'trustline_liabilities_not_zero',
    }),
    accountCase('sponsored_entries_reduce_minimum', plain(2n * XLM, { numSubentries: 2, numSponsored: 2 })),
    accountCase('sponsoring_entries_raise_minimum', plain(4n * XLM, { numSponsoring: 3 })),
    accountCase('native_selling_liabilities_reduce_spendable', plain(10n * XLM, { sellingLiabilitiesStroops: (3n * XLM).toString() })),
    {
      id: 'issued_receive_capacity',
      trustline: {
        limitStroops: MAX_INT64.toString(),
        balanceStroops: (MAX_INT64 - 50n * XLM).toString(),
        buyingLiabilitiesStroops: (20n * XLM).toString(),
      },
      expected: { receiveCapacityStroops: (30n * XLM).toString(), sendOfFortyDecision: 'block', reason: 'destination_trustline_full' },
    },
  ];
}

export function generateReserves(writer) {
  writer.write(mobile('reserves'), 'balances.json', {
    fixtureSet: 'reserves',
    requirements: ['5.8', '9.5', '26.5'],
    description:
      'Minimum balance = (2 + numSubentries + numSponsoring - numSponsored) x Base_Reserve. Spendable_XLM = balance - ' +
      'minimum balance - native selling liabilities, floored at 0. Receive capacity = limit - balance - buying liabilities. ' +
      'All values are integer stroops as decimal strings. Fee per operation is 100 stroops.',
    feePerOperationStroops: FEE.toString(),
    cases: cases(),
  });
}
