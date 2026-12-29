import 'package:shared_preferences/shared_preferences.dart';

/// Mutations run under StorageService.withWalletLock, separately from scan
/// checkpoints. A failed read must not turn an exclusion into a permission.
class DiscoveryExclusionStore {
  final Future<SharedPreferences> Function() _prefs;
  DiscoveryExclusionStore(this._prefs);

  String _key(String group) {
    if (group.trim().isEmpty) throw ArgumentError('Missing seed group');
    return 'discovery_exclusions_$group';
  }

  Future<Set<int>> read(String group) async {
    final prefs = await _prefs();
    final raw = prefs.getStringList(_key(group)) ?? const <String>[];
    return raw.map((s) {
      final index = int.tryParse(s);
      if (index == null || index < 0 || index >= 1 << 31 || s != '$index') {
        throw const FormatException('Invalid discovery exclusion');
      }
      return index;
    }).toSet();
  }

  Future<bool> contains(String group, int index) async =>
      (await read(group)).contains(index);

  Future<void> add(String group, int index) async {
    if (index < 0 || index >= 1 << 31) {
      throw RangeError('Invalid account index');
    }
    final values = await read(group);
    if (values.add(index)) await _write(group, values);
  }

  Future<void> remove(String group, int index) async {
    final values = await read(group);
    if (values.remove(index)) await _write(group, values);
  }

  Future<void> deleteGroup(String group) => _write(group, {});

  Future<void> _write(String group, Set<int> values) async {
    final prefs = await _prefs();
    final key = _key(group);
    try {
      final ok = values.isEmpty
          ? await prefs.remove(key)
          : await prefs.setStringList(
              key,
              (values.toList()..sort()).map((i) => '$i').toList(),
            );
      if (!ok) throw StateError('Could not persist discovery exclusions');
    } catch (_) {
      await prefs.reload();
      rethrow;
    }
  }
}
