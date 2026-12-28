import '../../../models/stellar/network.dart';
import '../../../models/stellar/values.dart';

// https://developers.circle.com/stablecoins/usdc-contract-addresses
// Release gate B7 still requires independent sign-off.
IssuedAsset pinnedUsdc(StellarNetwork network) =>
    IssuedAsset('USDC', switch (network) {
      StellarNetwork.pubnet =>
        'GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN',
      StellarNetwork.testnet =>
        'GBBD47IF6LWK7P7MDEVSCWR7DPUWV3NY3DTQEVFL4NAT4AQH3ZLLFLA5',
    });
