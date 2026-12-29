part of 'stellar_account_store.dart';

extension StellarJournalAccess on StellarAccountStore {
  /// Journal operations share the removal/reset queue and generation.
  Future<T> withJournal<T>(
    String wallet,
    Object generation,
    StellarNetwork network,
    Future<T> Function(
      Future<String?> Function(bool) read,
      Future<void> Function(bool, String) write,
    )
    action,
  ) => _queue.run(() async {
    void check() => _queue.check(wallet, generation);
    String key(bool archive) =>
        'stellar_journal_${archive ? 'archive_' : ''}v1_${stellarIdentity(wallet)}_${network.networkKey}';
    check();
    final result = await action(
      (archive) async {
        check();
        final raw = await _read(key(archive));
        check();
        return raw;
      },
      (archive, raw) async {
        check();
        await _write(key(archive), raw);
        check();
      },
    );
    check();
    return result;
  });
}
