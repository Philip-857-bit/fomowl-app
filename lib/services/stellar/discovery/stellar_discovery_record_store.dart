import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class StellarDiscoveryRecord {
  DateTime? lastStellarScanAt;
  final Set<int> recheck = {};
  bool coverageLimited = false;
}

class StellarDiscoveryRecordStore {
  final Future<SharedPreferences> Function() _prefs;
  StellarDiscoveryRecordStore(this._prefs);
  String _key(String group) => 'stellar_discovery_v1_$group';
  Future<StellarDiscoveryRecord> read(String group) async {
    final raw = (await _prefs()).getString(_key(group));
    final record = StellarDiscoveryRecord();
    if (raw == null) return record;
    try {
      final map = jsonDecode(raw) as Map;
      final at = map['lastStellarScanAt'];
      record.lastStellarScanAt = at == null
          ? null
          : DateTime.parse(at as String).toUtc();
      record.coverageLimited = map['coverageLimited'] as bool;
      for (final i in (map['recheck'] as List).cast<int>()) {
        if (i < 0 || i >= 20) throw const FormatException();
        record.recheck.add(i);
      }
      return record;
    } catch (_) {
      // Untrusted progress can only cause a rescan. Exclusions live separately.
      return StellarDiscoveryRecord();
    }
  }

  Future<void> saveLocked(String group, StellarDiscoveryRecord record) async {
    final saved = await (await _prefs()).setString(
      _key(group),
      jsonEncode({
        'lastStellarScanAt': record.lastStellarScanAt
            ?.toUtc()
            .toIso8601String(),
        'recheck': record.recheck.toList()..sort(),
        'coverageLimited': record.coverageLimited,
      }),
    );
    if (!saved) throw StateError('Stellar discovery checkpoint unavailable');
  }
}
