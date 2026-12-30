import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/services/walletconnect/authorization_queue.dart';

void main() {
  test(
    'one approval at a time, duplicate events share work, errors release slot',
    () async {
      final queue = AuthorizationQueue();
      final unlock = Completer<void>();
      final calls = <int>[];
      final first = queue.run('proposal:1', () async {
        calls.add(1);
        await unlock.future;
      });
      final duplicate = queue.run('proposal:1', () async {
        calls.add(99);
      });
      final second = queue.run('topic:2', () async {
        calls.add(2);
        throw StateError('cancelled');
      });
      final observed = expectLater(second, throwsStateError);
      final third = queue.run('topic:3', () async {
        calls.add(3);
      });
      await Future<void>.delayed(Duration.zero);
      expect(calls, [1]);
      unlock.complete();
      await Future.wait([first, duplicate, observed, third]);
      expect(calls, [1, 2, 3]);
    },
  );
}
