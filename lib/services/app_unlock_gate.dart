import 'dart:async';

class _UnlockWaiter {
  _UnlockWaiter(this.completer, this.timer);

  final Completer<bool> completer;
  final Timer timer;
}

/// Coordinates modal presentation (such as WalletConnect proposals and signing
/// sheets) with app-level lock/unlock and cold-start bootstrap transitions.
class AppUnlockGate {
  AppUnlockGate._();

  static bool _vaultLocked = true;
  static int _resumeChecksInFlight = 0;
  static String? _routeName;
  static final List<_UnlockWaiter> _waiters = <_UnlockWaiter>[];

  static bool get vaultLocked => _vaultLocked;
  static int get resumeChecksInFlight => _resumeChecksInFlight;
  static String? get routeName => _routeName;

  static bool get isBlockedOnboardingRoute => _routeName == '/welcome';

  static bool get isUnlockOrBootstrapRoute =>
      _routeName == '/' || _routeName == '/unlock';

  static bool get isReadyForModal =>
      !_vaultLocked &&
      _resumeChecksInFlight == 0 &&
      !isUnlockOrBootstrapRoute &&
      !isBlockedOnboardingRoute;

  static void setVaultLocked(bool locked) {
    if (_vaultLocked == locked) return;
    _vaultLocked = locked;
    _notifyWaiters();
  }

  static void beginResumeCheck() {
    _resumeChecksInFlight += 1;
  }

  static void endResumeCheck() {
    if (_resumeChecksInFlight > 0) {
      _resumeChecksInFlight -= 1;
    }
    _notifyWaiters();
  }

  static void setRouteName(String? routeName) {
    _routeName = routeName;
    _notifyWaiters();
  }

  static Future<bool> waitUntilReady({
    Duration timeout = const Duration(minutes: 2),
  }) {
    if (isReadyForModal) {
      return Future<bool>.value(true);
    }
    if (isBlockedOnboardingRoute) {
      return Future<bool>.value(false);
    }

    final completer = Completer<bool>();
    late final _UnlockWaiter waiter;
    final timer = Timer(timeout, () {
      _waiters.remove(waiter);
      if (!completer.isCompleted) {
        completer.complete(false);
      }
    });
    waiter = _UnlockWaiter(completer, timer);
    _waiters.add(waiter);
    return completer.future;
  }

  static void _notifyWaiters() {
    if (_waiters.isEmpty) return;
    if (isReadyForModal) {
      _resolveWaiters(true);
    } else if (isBlockedOnboardingRoute) {
      _resolveWaiters(false);
    }
  }

  static void _resolveWaiters(bool result) {
    final pending = List<_UnlockWaiter>.from(_waiters);
    _waiters.clear();
    for (final waiter in pending) {
      waiter.timer.cancel();
      if (!waiter.completer.isCompleted) {
        waiter.completer.complete(result);
      }
    }
  }

  static void resetForTesting({
    bool vaultLocked = false,
    String? routeName = '/shell',
  }) {
    _resolveWaiters(false);
    _vaultLocked = vaultLocked;
    _resumeChecksInFlight = 0;
    _routeName = routeName;
  }
}
