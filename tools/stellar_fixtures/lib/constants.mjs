// Public, non-secret fixture constants. Every mnemonic here is a published SEP-0005 test vector.

export const PASSPHRASES = {
  'stellar:pubnet': 'Public Global Stellar Network ; September 2015',
  'stellar:testnet': 'Test SDF Network ; September 2015',
};

// SEP-0005 Test 1 and Test 2 (https://github.com/stellar/stellar-protocol/blob/master/ecosystem/sep-0005.md).
export const SEP5 = {
  test1: {
    mnemonic: 'illness spike retreat truth genius clock brain pass fit cave bargain toe',
    seedHex:
      'e4a5a632e70943ae7f07659df1332160937fad82587216a4c64315a0fb39497ee4a01f76ddab4cba68147977f3a147b6ad584c41808e8238a07f6cc4b582f186',
    coinTypeKeyHex: 'e0eec84fe165cd427cb7bc9b6cfdef0555aa1cb6f9043ff1fe986c3c8ddd22e3',
    accounts: [
      'GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6',
      'GBAW5XGWORWVFE2XTJYDTLDHXTY2Q2MO73HYCGB3XMFMQ562Q2W2GJQX',
      'GAY5PRAHJ2HIYBYCLZXTHID6SPVELOOYH2LBPH3LD4RUMXUW3DOYTLXW',
      'GAOD5NRAEORFE34G5D4EOSKIJB6V4Z2FGPBCJNQI6MNICVITE6CSYIAE',
      'GBCUXLFLSL2JE3NWLHAWXQZN6SQC6577YMAU3M3BEMWKYPFWXBSRCWV4',
      'GBRQY5JFN5UBG5PGOSUOL4M6D7VRMAYU6WW2ZWXBMCKB7GPT3YCBU2XZ',
      'GBY27SJVFEWR3DUACNBSMJB6T4ZPR4C7ZXSTHT6GMZUDL23LAM5S2PQX',
      'GAY7T23Z34DWLSTEAUKVBPHHBUE4E3EMZBAQSLV6ZHS764U3TKUSNJOF',
      'GDJTCF62UUYSAFAVIXHPRBR4AUZV6NYJR75INVDXLLRZLZQ62S44443R',
      'GBTVYYDIYWGUQUTKX6ZMLGSZGMTESJYJKJWAATGZGITA25ZB6T5REF44',
    ],
  },
  test2: {
    mnemonic: 'resource asthma orphan phone ice canvas fire useful arch jewel impose vague theory cushion top',
    seedHex:
      '7b36d4e725b48695c3ffd2b4b317d5552cb157c1a26c46d36a05317f0d3053eb8b3b6496ba39ebd9312d10e3f9937b47a6790541e7c577da027a564862e92811',
    coinTypeKeyHex: '2e5d4e6b54a4b96c5e887c9ec92f619a3c134d8b1059dcef15c1a9b228ae3751',
    accounts: [
      'GAVXVW5MCK7Q66RIBWZZKZEDQTRXWCZUP4DIIFXCCENGW2P6W4OA34RH',
      'GDFCYVCICATX5YPJUDS22KM2GW5QU2KKSPPPT2IC5AQIU6TP3BZSLR5K',
      'GAUA3XK3SGEQFNCBM423WIM5WCZ4CR4ZDPDFCYSFLCTODGGGJMPOHAAE',
      'GAH3S77QXTAPZ77REY6LGFIJ2XWVXFOKXHCFLA6HQTL3POLVZJDHHUDM',
      'GCSCZVGV2Y3EQ2RATJ7TE6PVWTW5OH5SMG754AF6W6YM3KJF7RMNPB4Y',
    ],
  },
};

// Circle issuer table, retrieved 2026-12-26 (https://developers.circle.com/stablecoins/usdc-contract-addresses).
// Independent sign-off is still pending (blocker B7).
export const USDC_ISSUERS = {
  'stellar:pubnet': 'GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN',
  'stellar:testnet': 'GBBD47IF6LWK7P7MDEVSCWR7DPUWV3NY3DTQEVFL4NAT4AQH3ZLLFLA5',
};

// Deterministic transaction parameters shared by envelope fixtures.
export const TX = {
  network: 'stellar:testnet',
  sourceAccountSequence: '123456789012344', // the built transaction uses this + 1
  feePerOperation: '100',
  minTime: 0,
  maxTime: 1798281720, // 2026-12-26T11:22:00Z, illustrative ledger-derived maxTime
  muxedId: '420',
};

export const BASE_RESERVE_STROOPS = 5000000n;
export const MAX_INT64 = 9223372036854775807n;
export const MAX_UINT64 = 18446744073709551615n;
export const WALLET_IDENTITY = '0x9858EfFD232B4033E47d90003D41EC34EcaEda94';
