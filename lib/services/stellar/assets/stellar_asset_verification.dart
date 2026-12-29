import '../../../models/stellar/network.dart';
import '../../../models/stellar/values.dart';
import 'stellar_pinned_assets.dart';

final class StellarAssetVerification {
  final StellarNetwork network;
  final bool usdcListed;
  final Set<IssuedAsset> _verified;
  StellarAssetVerification._(this.network, this.usdcListed, this._verified);

  factory StellarAssetVerification(
    StellarNetwork network,
    Iterable<IssuedAsset> approved, {
    required void Function(String) report,
  }) {
    final pinned = pinnedUsdc(network);
    final curatedByCode = <String, IssuedAsset>{
      for (final meta in curatedStellarAssets(network))
        meta.asset.code: meta.asset,
    };
    var listed = false;
    var mismatch = false;
    final verified = <IssuedAsset>{};
    for (final asset in approved) {
      if (asset == pinned) listed = true;
      final expected = curatedByCode[asset.code];
      if (expected == asset) {
        verified.add(asset);
      } else if (expected != null && asset != expected) {
        mismatch = true;
      }
    }
    if (mismatch) report('pinned_issuer_mismatch');
    return StellarAssetVerification._(
      network,
      listed,
      Set<IssuedAsset>.unmodifiable(verified),
    );
  }

  bool isVerified(StellarAsset asset) =>
      asset is NativeXlm || _verified.contains(asset);
}
