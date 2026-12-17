import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/services/app_unlock_gate.dart';
import 'package:fomowl_wallet/services/wallet_vault_service.dart';

void main() {
  tearDown(() {
    AppUnlockGate.resetForTesting(vaultLocked: false, routeName: '/shell');
  });

  group('AppUnlockGate', () {
    test(
      'defers cold start until unlocked and shell route is active',
      () async {
        AppUnlockGate.resetForTesting(vaultLocked: true, routeName: '/');
        expect(AppUnlockGate.isReadyForModal, isFalse);

        var resolved = false;
        final waitFuture = AppUnlockGate.waitUntilReady().then((value) {
          resolved = true;
          return value;
        });

        await Future<void>.delayed(Duration.zero);
        expect(resolved, isFalse);

        AppUnlockGate.setRouteName('/unlock');
        await Future<void>.delayed(Duration.zero);
        expect(resolved, isFalse);

        // Even after vault unlocks, remain gated while still on /unlock.
        WalletVaultService.unlock();
        await Future<void>.delayed(Duration.zero);
        expect(resolved, isFalse);

        AppUnlockGate.setRouteName('/shell');
        expect(await waitFuture, isTrue);
      },
    );

    test('defers warm resume during lock check and unlock screen', () async {
      AppUnlockGate.resetForTesting(vaultLocked: false, routeName: '/shell');

      AppUnlockGate.beginResumeCheck();
      expect(AppUnlockGate.isReadyForModal, isFalse);

      final waitFuture = AppUnlockGate.waitUntilReady();

      await WalletVaultService.lockAll();
      AppUnlockGate.setRouteName('/unlock');
      expect(AppUnlockGate.isReadyForModal, isFalse);

      WalletVaultService.unlock();
      AppUnlockGate.setRouteName('/shell');
      // Still blocked until resume check finishes popping /unlock.
      expect(AppUnlockGate.isReadyForModal, isFalse);

      AppUnlockGate.endResumeCheck();
      expect(await waitFuture, isTrue);
    });

    test('resolves when warm resume check completes without locking', () async {
      AppUnlockGate.resetForTesting(vaultLocked: false, routeName: '/shell');
      AppUnlockGate.beginResumeCheck();

      var resolved = false;
      final waitFuture = AppUnlockGate.waitUntilReady().then((value) {
        resolved = true;
        return value;
      });

      await Future<void>.delayed(Duration.zero);
      expect(resolved, isFalse);

      AppUnlockGate.endResumeCheck();
      expect(await waitFuture, isTrue);
    });

    test('treats unnamed route as ready once vault is unlocked', () async {
      AppUnlockGate.resetForTesting(vaultLocked: true, routeName: null);
      final waitFuture = AppUnlockGate.waitUntilReady();

      WalletVaultService.unlock();
      expect(await waitFuture, isTrue);
    });

    test('resolves false immediately on onboarding /welcome route', () async {
      AppUnlockGate.resetForTesting(vaultLocked: true, routeName: '/welcome');
      expect(await AppUnlockGate.waitUntilReady(), isFalse);
    });

    test('resolves false on timeout without throwing', () async {
      AppUnlockGate.resetForTesting(vaultLocked: true, routeName: '/unlock');
      expect(
        await AppUnlockGate.waitUntilReady(
          timeout: const Duration(milliseconds: 20),
        ),
        isFalse,
      );
    });
  });
}
