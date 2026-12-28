import '../../../models/stellar/network.dart';
import '../../../models/stellar/values.dart';
import 'stellar_pinned_assets.dart';

final class StellarAssetVerification {
  final StellarNetwork network;
  final bool usdcListed;
  StellarAssetVerification._(this.network, this.usdcListed);

  factory StellarAssetVerification(
    StellarNetwork network,
    Iterable<IssuedAsset> approved, {
    required void Function(String) report,
  }) {
    final pinned = pinnedUsdc(network);
    var listed = false;
    var mismatch = false;
    for (final asset in approved) {
      if (asset == pinned) listed = true;
      if (asset.code == 'USDC' && asset != pinned) mismatch = true;
    }
    if (mismatch) report('pinned_issuer_mismatch');
    return StellarAssetVerification._(network, listed);
  }

  bool isVerified(StellarAsset asset) =>
      asset is NativeXlm || (usdcListed && asset == pinnedUsdc(network));
}
