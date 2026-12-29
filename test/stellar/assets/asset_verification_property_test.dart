import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/services/stellar/assets/stellar_pinned_assets.dart';
import 'package:fomowl_wallet/services/stellar/assets/stellar_asset_verification.dart';

final fixture = jsonDecode(
  File(
    'test/fixtures/stellar/acceptance/assets/identity.json',
  ).readAsStringSync(),
);
void main() {
  // Property 13
  test('both compiled issuer pins match the independent list', () {
    for (final row in fixture['pinnedIssuers']) {
      final net = StellarNetwork.tryParse(row['network'])!;
      expect(pinnedUsdc(net), IssuedAsset(row['code'], row['issuer']));
    }
  });
  for (final row in fixture['identity']) {
    test(row['id'], () {
      final n = StellarNetwork.tryParse(row['network'])!;
      final reports = <String>[];
      final raw = row['asset'];
      final gateway = row['gatewayAssets'];
      final approved = gateway == null
          ? [pinnedUsdc(n)]
          : [
              for (final a in gateway)
                if (a['issuer'] != null) IssuedAsset(a['code'], a['issuer']),
            ];
      final policy = StellarAssetVerification(n, approved, report: reports.add);
      if (raw == null) {
        expect(reports, [row['expected']['diagnostic']]);
        expect(policy.isVerified(approved.single), isFalse);
        expect(policy.isVerified(pinnedUsdc(n)), isFalse);
      } else {
        final asset = raw == 'native'
            ? StellarAsset.native
            : IssuedAsset(raw['code'], raw['issuer']);
        expect(policy.isVerified(asset), row['expected']['verified'] ?? false);
      }
    });
  }
  test('verification requires the exact network, code and gateway listing', () {
    for (var i = 0; i < 256; i++) {
      final n = StellarNetwork.values[i % 2];
      final pin = pinnedUsdc(n);
      final candidate = IssuedAsset(
        i & 2 == 0 ? 'USDC' : 'usdc',
        i & 4 == 0 ? pin.issuer : 'issuer$i',
      );
      final policy = StellarAssetVerification(n, [
        if (i & 8 == 0) candidate,
      ], report: (_) {});
      expect(policy.isVerified(candidate), i & 14 == 0);
      expect(policy.isVerified(StellarAsset.native), isTrue);
    }
  });
}
