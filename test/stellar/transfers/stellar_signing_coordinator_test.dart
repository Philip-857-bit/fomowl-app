import 'dart:convert';
import 'package:fomowl_wallet/models/stellar/journal.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fomowl_wallet/l10n/app_localizations.dart';
import 'package:fomowl_wallet/models/stellar/account.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/models/stellar/transaction.dart';
import 'package:fomowl_wallet/models/stellar/values.dart';
import 'package:fomowl_wallet/services/biometric_service.dart';
import 'package:fomowl_wallet/services/storage_service.dart';
import 'package:fomowl_wallet/services/wallet_two_factor_service.dart';
import 'package:fomowl_wallet/services/wallet_vault_service.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_account_store.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_admission_service.dart';
import 'package:fomowl_wallet/services/stellar/crypto/stellar_native_crypto.dart';
import 'package:fomowl_wallet/services/stellar/submission/journal_store.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_intent_service.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_memo_policy.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_signing_coordinator.dart';
import 'package:fomowl_wallet/src/rust/frb_generated.dart';
import 'package:fomowl_wallet/utils/sensitive_access_guard.dart';
import '../../helpers/bitcoin_memory_store.dart';
import 'send_gate_property_test.dart' show wallet, assets;

class _Admission extends Fake implements StellarAdmissionService {
  @override
  bool matchesWallet(String address) => address == 'wallet';
  @override
  bool canTransact(StellarNetwork n) => n == StellarNetwork.testnet;
}

class _Bio extends BiometricService {
  int calls = 0;
  @override
  Future<bool> isBiometricEnabled() async => true;
  @override
  Future<bool> authenticate({String localizedReason = ''}) async {
    calls++;
    return true;
  }
}

class _Factors extends WalletTwoFactorService {
  @override
  Future<Map<String, dynamic>> fetchTwoFactorStatus() async => {
    'success': true,
    'enabled': false,
  };
}

class _AuthStorage extends StorageService {
  @override
  Future<bool> hasPasscode() async => true;
  @override
  Future<bool> isTwoFactorEnabled() async => false;
}

void main() {
  setUpAll(() async => RustLib.init());
  testWidgets(
    'destination changes after authentication require a new review and only one journal insert',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final bio = _Bio();
      SensitiveAccessGuard.biometricServiceMock = bio;
      SensitiveAccessGuard.walletTwoFactorServiceMock = _Factors();
      SensitiveAccessGuard.storageMock = _AuthStorage();
      addTearDown(() {
        SensitiveAccessGuard.biometricServiceMock = null;
        SensitiveAccessGuard.walletTwoFactorServiceMock = null;
        SensitiveAccessGuard.storageMock = null;
      });
      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(),
        ),
      );
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(Scaffold));
      await tester.runAsync(() async {
        WalletVaultService.unlock();
        const n = StellarNetwork.testnet;
        final store = StellarAccountStore(
          MemoryStore(),
          SharedPreferences.getInstance,
        );
        final token = store.capture('wallet');
        const crypto = StellarNativeCrypto();
        final seed = Uint8List(64);
        final key = Uint8List(32)..[4] = 42;
        final sealed = await crypto.seal(seed, 0, key);
        final from = sealed.address;
        final to = await crypto.derive(seed, 1);
        await store.createIfAbsent(
          'wallet',
          0,
          StellarVaultRecord(from, sealed.encryptedVault, key),
          generation: token,
        );
        await store.publicStore.admit(
          'wallet',
          generation: token,
          index: 0,
          gAddress: from,
          admission: (
            network: n,
            admittedAt: DateTime.now(),
            policyStage: 'enabled',
          ),
        );
        final service = StellarSigningCoordinator(
          wallet: 'wallet',
          network: n,
          source: from,
          accounts: store,
          admission: _Admission(),
        );
        final seen = <StellarReview>[];
        final observation = (
          sequence: 42,
          closeTime: DateTime.now().toUtc().subtract(
            const Duration(seconds: 1),
          ),
        );
        ActiveStellarAccount active(String id) {
          final a = wallet(id, 100000000);
          return ActiveStellarAccount(
            n,
            id,
            observedLedger: observation,
            sequence: a.sequence,
            subentryCount: 0,
            numSponsoring: 0,
            numSponsored: 0,
            balances: a.balances,
            signers: a.signers,
            thresholds: a.thresholds,
          );
        }

        final result = await service.confirmAndPersist(
          context: context,
          request: (
            operation: StellarOperation.payment,
            destination: StellarDestination.account(to),
            asset: StellarAsset.native,
            amountOrLimit: BigInt.from(20000000),
            memo: MemoInput(StellarMemoType.text, 'test', MemoOrigin.manual),
          ),
          acknowledgedNoMemo: false,
          refresh: () async => (
            source: active(from),
            recipient: seen.isEmpty
                ? AccountAbsent(n, to, observation)
                : active(to),
            ledger: (
              network: n,
              observedLedger: observation,
              baseReserveStroops: BigInt.from(5000000),
              baseFeeStroops: BigInt.from(100),
            ),
            fees: null,
            assets: assets,
            flag: MemoFlag.required,
            memoObservation: observation,
          ),
          confirm: (review) async {
            seen.add(review);
            return true;
          },
        );
        expect(seen.map((v) => v.intent.summary.operation), [
          StellarOperation.createAccount,
          StellarOperation.payment,
        ]);
        expect(bio.calls, 2);
        expect(
          seen.every((v) => v.intent.intentId == service.intentId),
          isTrue,
        );
        final entry = (await JournalStore(
          store,
          'wallet',
          n,
        ).snapshot()).active.single;
        expect(entry.identity.transactionHash, result!.transactionHash);
        expect(entry.envelopeXdr, isNotEmpty);
        expect(entry.attempts, isEmpty);
        expect(await verifyJournalEntry(entry), entry.identity.transactionHash);
        JournalEntry changed({
          String? body,
          StellarNetwork? network,
          BigInt? sequence,
        }) {
          final id = entry.identity;
          return JournalEntry(
            identity: (
              network: network ?? id.network,
              source: id.source,
              sequence: sequence ?? id.sequence,
              transactionHash: id.transactionHash,
              summary: id.summary,
              intentId: id.intentId,
            ),
            envelopeXdr: body ?? entry.envelopeXdr,
            maxTime: entry.maxTime,
            state: entry.state,
            attempts: entry.attempts,
            createdAt: entry.createdAt,
            updatedAt: entry.updatedAt,
          );
        }

        final bytes = base64Decode(entry.envelopeXdr);
        bytes.last ^= 1;
        for (final invalid in [
          changed(body: base64Encode(bytes)),
          changed(network: StellarNetwork.pubnet),
          changed(sequence: BigInt.from(42)),
        ]) {
          await expectLater(verifyJournalEntry(invalid), throwsA(anything));
        }
      });
    },
  );
}
