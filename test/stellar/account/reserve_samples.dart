import 'package:fomowl_wallet/models/stellar/account.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';

const network = StellarNetwork.testnet;
final now = DateTime.utc(2026, 12, 28);
ObservedLedger observed([int age = 0]) =>
    (sequence: 42, closeTime: now.subtract(Duration(seconds: age)));
LedgerParameters params(
  int reserve, {
  int age = 0,
  StellarNetwork net = network,
}) => (
  network: net,
  observedLedger: observed(age),
  baseReserveStroops: BigInt.from(reserve),
  baseFeeStroops: BigInt.one,
);

ActiveStellarAccount active(
  int total, {
  int age = 0,
  int selling = 0,
  int sub = 0,
  int sponsoring = 0,
  int sponsored = 0,
}) => ActiveStellarAccount(
  network,
  'G',
  observedLedger: observed(age),
  sequence: BigInt.one,
  subentryCount: sub,
  numSponsoring: sponsoring,
  numSponsored: sponsored,
  balances: [
    (
      asset: StellarAsset.native,
      balance: BigInt.from(total),
      sellingLiabilities: BigInt.from(selling),
      buyingLiabilities: BigInt.zero,
      trustline: null,
    ),
  ],
  signers: const [],
  thresholds: (masterWeight: 1, low: 1, medium: 1, high: 1),
);
