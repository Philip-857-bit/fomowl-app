import 'stellar_error_mapper.dart';

/// Shared by a wallet session across both networks.
class StellarRequestBudget {
  final _calls = <String, List<DateTime>>{};
  DateTime? _retryAt;
  void defer(DateTime now, int seconds) {
    final until = now.add(Duration(seconds: seconds.clamp(1, 2147483647)));
    if (_retryAt == null || until.isAfter(_retryAt!)) _retryAt = until;
  }

  void take(String op, DateTime now) {
    DateTime? wait = _retryAt;
    final limits = <String, (int, int)>{
      'all': (60, 60),
      if (op == 'postSubmit') op: (20, 60),
      if (op == 'postActivity') op: (10, 60),
      if (op == 'postDestination') op: (1, 3),
    };
    for (final entry in limits.entries) {
      final calls = _calls.putIfAbsent(entry.key, () => []);
      final (count, seconds) = entry.value;
      final span = Duration(seconds: seconds);
      calls.removeWhere((time) => !time.add(span).isAfter(now));
      if (calls.length >= count) {
        final until = calls.first.add(span);
        if (wait == null || until.isAfter(wait)) wait = until;
      }
    }
    if (wait != null && wait.isAfter(now)) {
      throw StellarGatewayError(
        'STELLAR_RATE_LIMITED',
        retryAfterSeconds: (wait.difference(now).inMicroseconds / 1000000)
            .ceil(),
      );
    }
    for (final key in limits.keys) {
      _calls[key]!.add(now);
    }
  }
}
