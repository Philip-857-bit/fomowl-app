import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../models/stellar/network.dart';

String stellarIdentity(String wallet) {
  final id = wallet.trim().toLowerCase();
  if (id.isEmpty || id.length > 128) {
    throw const FormatException('Invalid wallet identity');
  }
  return Uri.encodeComponent(id);
}

void checkStellarSlot(int index, String address) {
  // Native StrKey verification is required before admission.
  if (index < 0 ||
      index >= 1 << 31 ||
      !RegExp(r'^G[A-Z2-7]{55}$').hasMatch(address)) {
    throw const FormatException('Invalid Stellar account');
  }
}

/// Shared across storage facades. Capture before native work and check again
/// inside the serialized write so removal or reset supersedes stale work.
class StellarStorageQueue {
  Future<void> _tail = Future.value();
  final _epochs = <String, Object>{};

  Object capture(String wallet) =>
      _epochs.putIfAbsent(stellarIdentity(wallet), Object.new);

  void revoke(String wallet) => _epochs.remove(stellarIdentity(wallet));
  void revokeAll() => _epochs.clear();

  void check(String wallet, Object generation) {
    if (!identical(_epochs[stellarIdentity(wallet)], generation)) {
      throw StateError('Stellar wallet context changed');
    }
  }

  Future<T> run<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

typedef PolicyAdmissionRecord = ({
  StellarNetwork network,
  DateTime admittedAt,
  String policyStage,
});
typedef StellarPublicAccount = ({
  int index,
  String gAddress,
  PolicyAdmissionRecord admission,
});

/// Only public metadata is accepted here. Offline reads never touch custody.
class StellarPublicStore {
  final Future<SharedPreferences> Function() _prefs;
  final StellarStorageQueue _queue;
  StellarPublicStore(this._prefs, this._queue);

  String _key(String wallet) => 'stellar_public_v1_${stellarIdentity(wallet)}';

  Map<String, dynamic>? _load(SharedPreferences prefs, String wallet) {
    final raw = prefs.getString(_key(wallet));
    if (raw == null) return null;
    try {
      if (raw.length > 2048) throw const FormatException();
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['schema'] != 1 || data.length != 4) {
        throw const FormatException();
      }
      checkStellarSlot(data['index'] as int, data['gAddress'] as String);
      final admissions = data['admissions'] as Map<String, dynamic>;
      for (final entry in admissions.entries) {
        final network = StellarNetwork.tryParse(entry.key);
        final record = entry.value as Map<String, dynamic>;
        if (network == null ||
            network.networkKey != entry.key ||
            record.length != 2 ||
            !DateTime.parse(record['admittedAt'] as String).isUtc ||
            !_validStage(record['policyStage'] as String)) {
          throw const FormatException();
        }
      }
      return data;
    } catch (_) {
      throw const FormatException('Invalid Stellar public metadata');
    }
  }

  bool _validStage(String stage) =>
      RegExp(r'^[a-zA-Z0-9_-]{1,32}$').hasMatch(stage);

  Future<StellarPublicAccount?> read(String wallet, StellarNetwork network) =>
      _queue.run(() async {
        final data = _load(await _prefs(), wallet);
        if (data == null) return null;
        final record = data['admissions'][network.networkKey];
        if (record == null) return null;
        return (
          index: data['index'] as int,
          gAddress: data['gAddress'] as String,
          admission: (
            network: network,
            admittedAt: DateTime.parse(record['admittedAt'] as String),
            policyStage: record['policyStage'] as String,
          ),
        );
      });

  Future<void> admit(
    String wallet, {
    required Object generation,
    bool Function()? stillValid,
    required int index,
    required String gAddress,
    required PolicyAdmissionRecord admission,
  }) => _queue.run(() async {
    checkStellarSlot(index, gAddress);
    if (!_validStage(admission.policyStage)) {
      throw const FormatException('Invalid stage');
    }
    final prefs = await _prefs();
    final data = _load(prefs, wallet);
    if (data != null &&
        (data['index'] != index || data['gAddress'] != gAddress)) {
      throw StateError('Stellar public account mismatch');
    }
    final admissions = (data?['admissions'] as Map<String, dynamic>?) ?? {};
    admissions[admission.network.networkKey] = {
      'admittedAt': admission.admittedAt.toUtc().toIso8601String(),
      'policyStage': admission.policyStage,
    };
    _queue.check(wallet, generation);
    if (stillValid?.call() == false) {
      throw StateError('Stellar session changed');
    }
    final saved = await prefs.setString(
      _key(wallet),
      jsonEncode({
        'schema': 1,
        'index': index,
        'gAddress': gAddress,
        'admissions': admissions,
      }),
    );
    if (!saved) {
      await prefs.reload();
      throw StateError('Stellar metadata write failed');
    }
    _queue.check(wallet, generation);
    if (stillValid?.call() == false) {
      throw StateError('Stellar session changed');
    }
  });

  /// Called inside the same queue as custody removal.
  Future<void> deleteLocked(String wallet) async {
    final prefs = await _prefs();
    if (prefs.containsKey(_key(wallet)) && !await prefs.remove(_key(wallet))) {
      await prefs.reload();
      throw StateError('Stellar metadata removal failed');
    }
  }
}
