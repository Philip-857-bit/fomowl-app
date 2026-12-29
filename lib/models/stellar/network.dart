import '../chain.dart';

enum StellarNetwork {
  pubnet,
  testnet;

  String get networkKey => NetworkKey.stellar(name);

  static StellarNetwork? tryParse(String? key) =>
      switch (key?.trim().toLowerCase()) {
        'stellar:pubnet' => pubnet,
        'stellar:testnet' => testnet,
        _ => null,
      };
}
