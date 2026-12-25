import 'dart:async';

/// Serialize the full approval lifecycle, including authentication and response.
/// Duplicate events share a single handler. Never release the slot on a timer
/// while a previous modal could still be visible.
class AuthorizationQueue {
  final _active = <String, Future<void>>{};
  Future<void> _tail = Future<void>.value();

  Future<void> run(String key, Future<void> Function() action) {
    final existing = _active[key];
    if (existing != null) return existing;
    final result = _tail.then((_) => action()).whenComplete(() {
      _active.remove(key);
    });
    _active[key] = result;
    _tail = result.catchError((Object _) {});
    return result;
  }
}
