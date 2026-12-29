import '../../../models/stellar/network.dart';
import '../../../models/stellar/values.dart';

typedef StellarAssetMeta = ({
  IssuedAsset asset,
  String displayName,
  String coinGeckoId,
  bool clawbackEnabled,
});

// https://developers.circle.com/stablecoins/usdc-contract-addresses
// Release gate B7 still requires independent sign-off.
IssuedAsset pinnedUsdc(StellarNetwork network) =>
    IssuedAsset('USDC', switch (network) {
      StellarNetwork.pubnet =>
        'GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN',
      StellarNetwork.testnet =>
        'GBBD47IF6LWK7P7MDEVSCWR7DPUWV3NY3DTQEVFL4NAT4AQH3ZLLFLA5',
    });

// Verified against Circle stellar.toml / Horizon (see backend asset-registry-expansion-review.md).
IssuedAsset pinnedEurc(StellarNetwork network) =>
    IssuedAsset('EURC', switch (network) {
      StellarNetwork.pubnet =>
        'GDHU6WRG4IEQXM5NZ4BMPKOXHW76MZM4Y2IEMFDVXBSDP6SJY4ITNPP2',
      StellarNetwork.testnet =>
        'GB3Q6QDZYTHWT7E5PVS3W7FUT5GVAFC5KSZFFLPU25GO7VTC3NM2ZTVO',
    });

// Verified against Paxos stellar.toml / Horizon (credit_alphanum12, clawback enabled).
IssuedAsset pinnedPyusd(StellarNetwork network) =>
    IssuedAsset('PYUSD', switch (network) {
      StellarNetwork.pubnet =>
        'GDQE7IXJ4HUHV6RQHIUPRJSEZE4DRS5WY577O2FY6YQ5LVWZ7JZTU2V5',
      StellarNetwork.testnet =>
        'GBT2KJDKUZYZTQPCSR57VZT5NJHI4H7FOB5LT5FPRWSR7I5B4FS3UU7G',
    });

List<StellarAssetMeta> curatedStellarAssets(StellarNetwork network) => [
  (
    asset: pinnedUsdc(network),
    displayName: 'USD Coin',
    coinGeckoId: 'usd-coin',
    clawbackEnabled: false,
  ),
  (
    asset: pinnedEurc(network),
    displayName: 'Euro Coin',
    coinGeckoId: 'euro-coin',
    clawbackEnabled: false,
  ),
  (
    asset: pinnedPyusd(network),
    displayName: 'PayPal USD',
    coinGeckoId: 'paypal-usd',
    clawbackEnabled: true,
  ),
];

StellarAssetMeta? stellarAssetMeta(StellarNetwork network, IssuedAsset asset) {
  for (final meta in curatedStellarAssets(network)) {
    if (meta.asset == asset) return meta;
  }
  return null;
}
