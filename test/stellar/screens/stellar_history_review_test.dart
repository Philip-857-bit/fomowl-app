import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/screens/wallet/stellar/history/stellar_history_tile.dart';

void main() {
  test(
    'support export is restricted to the network, hash, sequence and explorer',
    () {
      final hash = 'a' * 64;
      final lines = publicReviewDetails(
        StellarNetwork.testnet,
        hash,
        BigInt.from(42),
      ).split('\n');
      expect(lines, [
        'stellar:testnet',
        hash,
        '42',
        'https://stellar.expert/explorer/testnet/tx/$hash',
      ]);
      expect(
        () => publicReviewDetails(StellarNetwork.pubnet, 'invalid', BigInt.one),
        throwsFormatException,
      );
    },
  );
}
