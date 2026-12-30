import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/services/stellar/crypto/stellar_native_crypto.dart';
import 'package:fomowl_wallet/src/rust/frb_generated.dart';
import 'package:fomowl_wallet/src/rust/api/stellar_transaction.dart';
import 'package:fomowl_wallet/src/rust/api/stellar_vault.dart';

void main() {
  setUpAll(() async => RustLib.init());
  const crypto = StellarNativeCrypto();
  final seed = Uint8List.fromList(List.generate(64, (i) => i));
  final key = Uint8List(32)..[0] = 1;
  test(
    'vault rejects malformed records and a different derived account',
    () async {
      final sealed = await crypto.seal(seed, 0, key);
      for (final pair in [
        (sealed.address, '{}'),
        (sealed.address, sealed.encryptedVault.substring(1)),
        (await crypto.derive(seed, 1), sealed.encryptedVault),
      ]) {
        await expectLater(
          openStellarVault(
            address: pair.$1,
            encryptedVault: pair.$2,
            wrappingKey: key,
          ),
          throwsA(anything),
        );
      }
    },
  );
  test(
    'StrKey round trip preserves maximum muxed ID and rejects malformed input',
    () async {
      final base = await crypto.derive(seed, 0);
      const max = '18446744073709551615';
      final muxed = await crypto.mux(base, max);
      final d = await crypto.decode(muxed);
      expect(d.baseAccount, base);
      expect(d.muxedId, max);
      expect((await crypto.decode(base)).muxedId, isNull);
      await expectLater(crypto.decode('${base}A'), throwsA(anything));
      await expectLater(
        crypto.mux(base, '18446744073709551616'),
        throwsA(anything),
      );
    },
  );
  test(
    'sealed account signs only with correct key and current sequence',
    () async {
      final sealed = await crypto.seal(seed, 0, key);
      expect(sealed.address, await crypto.derive(seed, 0));
      final intent = StellarIntentDto(
        network: StellarNetworkDto.testnet,
        source: sealed.address,
        sequence: '9007199254740993',
        feePerOperation: '100',
        confirmedMaxFee: '100',
        maxTime: '1200',
        memoKind: StellarMemoKindDto.none,
        memoValue: '',
        operation: StellarOperationDto(
          kind: StellarOperationKindDto.payment,
          destination: await crypto.derive(seed, 1),
          units: '1',
          destAsset: null,
          destMin: null,
          path: const [],
        ),
      );
      var authorized = true;
      Future<SignedStellarDto> sign(Uint8List k, String seq) => crypto.sign(
        authorizationStillValid: () => authorized,
        intent: intent,
        encryptedVault: sealed.encryptedVault,
        key: k,
        refreshedSequence: seq,
        ledgerCloseTime: '1000',
      );
      const seq = '9007199254740992';
      final result = await sign(key, seq);
      expect(result.hashHex, matches(RegExp(r'^[a-f0-9]{64}$')));
      expect(result.envelope, isNotEmpty);
      await expectLater(sign(Uint8List(32), seq), throwsA(anything));
      await expectLater(sign(key, '1'), throwsA(anything));
      final pending = sign(key, seq);
      authorized = false;
      await expectLater(pending, throwsStateError);
      final handle = await openStellarVault(
        address: sealed.address,
        encryptedVault: sealed.encryptedVault,
        wrappingKey: key,
      );
      try {
        await handle.lock();
        await expectLater(
          handle.signTransaction(
            intent: intent,
            refreshedSequence: seq,
            ledgerCloseTime: '1000',
          ),
          throwsA(anything),
        );
      } finally {
        handle.dispose();
      }
    },
  );
}
