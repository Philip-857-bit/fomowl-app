// R26.10, R8, R10, R24.5: asset identity, counterfeit issuers, trustline states and issuer destinations.
import { Account, MuxedAccount } from '@stellar/stellar-sdk';
import { MAX_INT64, USDC_ISSUERS } from '../constants.mjs';
import { ROLES } from '../keys.mjs';
import { mobile } from '../targets.mjs';

const XLM = 10000000n;

function pinned() {
  return Object.entries(USDC_ISSUERS).map(([network, issuer]) => ({
    network,
    code: 'USDC',
    issuer,
    signOff: { status: 'pending', blocker: 'B7' },
  }));
}

function identityCases() {
  const testnetIssuer = USDC_ISSUERS['stellar:testnet'];
  const counterfeit = ROLES.counterfeitIssuer().publicKey();
  return [
    { id: 'native_xlm', network: 'stellar:testnet', asset: 'native', expected: { verified: true } },
    { id: 'pinned_usdc', network: 'stellar:testnet', asset: { code: 'USDC', issuer: testnetIssuer }, expected: { verified: true } },
    {
      id: 'counterfeit_usdc_same_code',
      network: 'stellar:testnet',
      asset: { code: 'USDC', issuer: counterfeit },
      expected: { verified: false, display: 'read_only_unverified_full_issuer', addTrustlineDecision: 'block', sendDecision: 'block' },
    },
    {
      id: 'pubnet_issuer_on_testnet',
      network: 'stellar:testnet',
      asset: { code: 'USDC', issuer: USDC_ISSUERS['stellar:pubnet'] },
      expected: { verified: false, reason: 'issuer_pinned_for_other_network' },
    },
    {
      id: 'lowercase_code_is_different_asset',
      network: 'stellar:testnet',
      asset: { code: 'usdc', issuer: testnetIssuer },
      expected: { verified: false, reason: 'asset_code_is_case_sensitive' },
    },
    {
      id: 'gateway_list_disagrees_with_pinned_issuer',
      network: 'stellar:testnet',
      gatewayAssets: [
        { kind: 'native', code: 'XLM', issuer: null, displayName: 'Stellar Lumens', decimals: 7, logoRef: 'xlm' },
        { kind: 'credit_alphanum4', code: 'USDC', issuer: counterfeit, displayName: 'USD Coin', decimals: 7, logoRef: 'usdc' },
      ],
      // Verified_Asset needs both the Pinned_Issuer and gateway approval (glossary, R8.4, R8.5).
      // The gateway lists only a counterfeit USDC, so no USDC is verified on this network.
      expected: {
        gatewayUsdcEntry: 'unverified',
        diagnostic: 'pinned_issuer_mismatch',
        pinnedUsdcVerified: false,
        pinnedUsdcReason: 'pinned_issuer_not_approved_by_gateway',
        onlyVerifiableUsdcIssuer: testnetIssuer,
        addTrustlineDecision: 'block',
        sendDecision: 'block',
      },
    },
    {
      id: 'qr_deep_link_unverified_asset',
      network: 'stellar:testnet',
      source: 'deep_link',
      asset: { code: 'USDC', issuer: counterfeit },
      expected: { addTrustlineDecision: 'block', reason: 'asset_not_verified' },
    },
  ];
}

function trustlineCases() {
  const issuer = USDC_ISSUERS['stellar:testnet'];
  return [
    {
      id: 'destination_trustline_unauthorized',
      trustline: { asset: { code: 'USDC', issuer }, status: 'present', authorization: 'unauthorized' },
      expected: { sendDecision: 'block', reason: 'destination_trustline_unauthorized' },
    },
    {
      id: 'destination_trustline_maintain_liabilities_only',
      trustline: { asset: { code: 'USDC', issuer }, status: 'present', authorization: 'authorized_to_maintain_liabilities' },
      expected: { sendDecision: 'block', reason: 'destination_trustline_unauthorized' },
    },
    {
      id: 'destination_trustline_full',
      trustline: { asset: { code: 'USDC', issuer }, status: 'present', authorization: 'authorized', receiveCapacityStroops: '0' },
      amountStroops: (1n * XLM).toString(),
      expected: { sendDecision: 'block', reason: 'destination_trustline_full' },
    },
    {
      id: 'destination_trustline_absent',
      trustline: { asset: { code: 'USDC', issuer }, status: 'absent' },
      expected: { sendDecision: 'block', reason: 'destination_trustline_absent' },
    },
    {
      id: 'destination_trustline_unavailable',
      trustline: { asset: { code: 'USDC', issuer }, status: 'unavailable' },
      expected: { sendDecision: 'block', reason: 'destination_preflight_unavailable' },
    },
    {
      id: 'own_trustline_created_at_max_limit',
      expected: { limitStroops: MAX_INT64.toString() },
    },
  ];
}

function issuerDestinationCases() {
  const issuer = USDC_ISSUERS['stellar:testnet'];
  const muxedIssuer = new MuxedAccount(new Account(issuer, '0'), '1').accountId();
  return [
    {
      id: 'usdc_to_issuer_g_address',
      destination: issuer,
      asset: { code: 'USDC', issuer },
      expected: { sendDecision: 'block', reason: 'payment_to_asset_issuer' },
    },
    {
      id: 'usdc_to_issuer_m_address',
      destination: muxedIssuer,
      destinationBaseAccount: issuer,
      asset: { code: 'USDC', issuer },
      expected: { sendDecision: 'block', reason: 'payment_to_asset_issuer' },
    },
  ];
}

export function generateAssets(writer) {
  writer.write(mobile('assets'), 'identity.json', {
    fixtureSet: 'assets',
    requirements: ['8.4', '8.5', '8.6', '8.7', '8.12', '8.13', '8.14', '8.15', '10.2', '10.4', '10.10', '24.5', '26.10'],
    description:
      'Asset identity is (network, code, issuer). USDC is verified only with the compiled Pinned_Issuer for the active ' +
      'network. Pinned issuer values await independent sign-off (B7).',
    pinnedIssuers: pinned(),
    identity: identityCases(),
    trustlines: trustlineCases(),
    issuerDestinations: issuerDestinationCases(),
  });
}
