import 'dart:convert';
import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../models/stellar/network.dart';
import '../../secure_store.dart';
import 'stellar_public_store.dart';

part 'stellar_journal_access.dart';

/// The caller wipes wrappingKey after use. Never log the serialized form.
final class StellarVaultRecord {
  final String gAddress;
  final String encryptedVault;
  final Uint8List wrappingKey;
  StellarVaultRecord(this.gAddress, this.encryptedVault, this.wrappingKey);

  void wipe() => wrappingKey.fillRange(0, wrappingKey.length, 0);

  void _validate() {
    try {
      if (encryptedVault.length > 2048 || wrappingKey.length != 32) {
        throw const FormatException();
      }
      final v = jsonDecode(encryptedVault) as Map;
      if (v.length != 6 ||
          v['version'] != 1 ||
          v['family'] != 'stellar' ||
          v['algorithm'] != 'AES-256-GCM' ||
          v['address'] != gAddress ||
          !RegExp(r'^[0-9a-f]{24}$').hasMatch(v['nonce_hex'] as String) ||
          !RegExp(r'^[0-9a-f]{96}$').hasMatch(v['ciphertext_hex'] as String)) {
        throw const FormatException();
      }
    } catch (_) {
      throw const FormatException('Invalid Stellar vault envelope');
    }
  }

  String _encode() {
    _validate();
    return jsonEncode({
      'schema': 1,
      'gAddress': gAddress,
      'encryptedVault': encryptedVault,
      'wrappingKey': base64Encode(wrappingKey),
    });
  }

  static StellarVaultRecord _decode(String raw, String address) {
    Uint8List? key;
    try {
      if (raw.length > 4096) throw const FormatException();
      final data = jsonDecode(raw) as Map;
      if (data.length != 4 ||
          data['schema'] != 1 ||
          data['gAddress'] != address) {
        throw const FormatException();
      }
      key = base64Decode(data['wrappingKey'] as String);
      if (base64Encode(key) != data['wrappingKey']) {
        throw const FormatException();
      }
      return StellarVaultRecord(address, data['encryptedVault'] as String, key)
        .._validate();
    } catch (_) {
      key?.fillRange(0, key.length, 0);
      throw const FormatException('Invalid protected Stellar record');
    }
  }
}

typedef _Manifest = ({bool removed, Map<String, dynamic> accounts});

class StellarAccountStore {
  static final _queues = Expando<StellarStorageQueue>();
  final SecureStore _secure;
  final StellarStorageQueue _queue;
  final StellarPublicStore publicStore;
  factory StellarAccountStore(
    SecureStore secure,
    Future<SharedPreferences> Function() prefs,
  ) {
    final queue = _queues[secure] ??= StellarStorageQueue();
    return StellarAccountStore._(
      secure,
      queue,
      StellarPublicStore(prefs, queue),
    );
  }
  StellarAccountStore._(this._secure, this._queue, this.publicStore);

  Object capture(String wallet) => _queue.capture(wallet);
  void revoke(String wallet) => _queue.revoke(wallet);

  String _manifestKey(String wallet) =>
      'stellar_manifest_v1_${stellarIdentity(wallet)}';
  String _key(String wallet, int index) =>
      'stellar_vault_v1_${stellarIdentity(wallet)}_$index';

  Future<String?> _read(String key) async {
    try {
      return await _secure.read(key: key);
    } catch (_) {
      throw StateError('Stellar secure read failed');
    }
  }

  Future<void> _write(String key, String value) async {
    try {
      await _secure.write(key: key, value: value);
      if (await _read(key) != value) throw StateError('Readback mismatch');
    } catch (_) {
      throw StateError('Stellar secure write failed');
    }
  }

  Future<void> _delete(String key) async {
    try {
      await _secure.delete(key: key);
      if (await _read(key) != null) throw StateError('Delete mismatch');
    } catch (_) {
      throw StateError('Stellar secure deletion failed');
    }
  }

  Future<_Manifest> _manifest(String wallet) async {
    final raw = await _read(_manifestKey(wallet));
    if (raw == null) return (removed: false, accounts: <String, dynamic>{});
    try {
      if (raw.length > 65536) throw const FormatException();
      final data = jsonDecode(raw) as Map;
      if (data['schema'] != 1 || data.length != 3) {
        throw const FormatException();
      }
      final accounts = data['accounts'] as Map<String, dynamic>;
      for (final entry in accounts.entries) {
        final index = int.parse(entry.key);
        final slot = entry.value as Map;
        checkStellarSlot(index, slot['gAddress'] as String);
        if (index.toString() != entry.key ||
            slot.length != (slot['pending'] == true ? 2 : 1)) {
          throw const FormatException();
        }
      }
      return (removed: data['removed'] as bool, accounts: accounts);
    } catch (_) {
      throw const FormatException('Invalid Stellar manifest');
    }
  }

  Future<void> _save(
    String wallet,
    Map<String, dynamic> accounts, {
    bool removed = false,
  }) {
    final raw = jsonEncode({
      'schema': 1,
      'removed': removed,
      'accounts': accounts,
    });
    if (raw.length > 65536) throw StateError('Stellar manifest full');
    return _write(_manifestKey(wallet), raw);
  }

  Future<StellarVaultRecord?> read(
    String wallet,
    int index, {
    required Object generation,
  }) => _queue.run(() async {
    if (index < 0 || index >= 1 << 31) {
      throw const FormatException('Invalid account index');
    }
    final manifest = await _manifest(wallet);
    if (manifest.removed) throw StateError('Stellar removal incomplete');
    final slot = manifest.accounts['$index'];
    final raw = await _read(_key(wallet, index));
    _queue.check(wallet, generation);
    if (raw == null && (slot == null || slot['pending'] == true)) return null;
    if (raw == null || slot == null) {
      throw StateError('Inconsistent Stellar custody');
    }
    final address = slot['gAddress'] as String;
    final record = StellarVaultRecord._decode(raw, address);
    try {
      if (slot['pending'] == true) {
        manifest.accounts['$index'] = {'gAddress': address};
        await _save(wallet, manifest.accounts);
      }
      _queue.check(wallet, generation);
      return record;
    } catch (_) {
      record.wipe();
      rethrow;
    }
  });

  /// Reserve the slot before storing bytes. Interrupted writes remain discoverable
  /// for removal. A committed slot without a vault must never be re-derived.
  Future<bool> createIfAbsent(
    String wallet,
    int index,
    StellarVaultRecord record, {
    required Object generation,
    bool Function()? stillValid,
  }) => _queue.run(() async {
    checkStellarSlot(index, record.gAddress);
    final manifest = await _manifest(wallet);
    final slot = manifest.accounts['$index'];
    if (manifest.removed ||
        (slot != null && slot['gAddress'] != record.gAddress)) {
      throw StateError('Stellar custody mismatch');
    }
    final key = _key(wallet, index);
    final existing = await _read(key);
    _queue.check(wallet, generation);
    if (stillValid?.call() == false) {
      throw StateError('Stellar session changed');
    }
    if (existing != null) {
      if (slot == null) throw StateError('Missing Stellar manifest');
      StellarVaultRecord._decode(existing, record.gAddress).wipe();
      return false;
    }
    if (slot != null && slot['pending'] != true) {
      throw StateError('Missing Stellar vault');
    }
    final encoded = record._encode();
    manifest.accounts['$index'] = {
      'gAddress': record.gAddress,
      'pending': true,
    };
    await _save(wallet, manifest.accounts);
    _queue.check(wallet, generation);
    if (stillValid?.call() == false) {
      throw StateError('Stellar session changed');
    }
    await _write(key, encoded);
    _queue.check(wallet, generation);
    if (stillValid?.call() == false) {
      throw StateError('Stellar session changed');
    }
    manifest.accounts['$index'] = {'gAddress': record.gAddress};
    await _save(wallet, manifest.accounts);
    _queue.check(wallet, generation);
    if (stillValid?.call() == false) {
      throw StateError('Stellar session changed');
    }
    return true;
  });

  Future<void> deleteWallet(String wallet, {int? knownIndex}) {
    revoke(wallet);
    return _queue.run(() async {
      try {
        _Manifest manifest;
        try {
          manifest = await _manifest(wallet);
        } on FormatException {
          // Only explicit removal can bypass malformed metadata. Secure
          // storage I/O errors still propagate, preserving retry evidence.
          if (knownIndex == null) rethrow;
          manifest = (removed: true, accounts: <String, dynamic>{});
        }
        await publicStore.deleteLocked(wallet);
        if (manifest.accounts.isNotEmpty) {
          await _save(wallet, manifest.accounts, removed: true);
          for (final index in manifest.accounts.keys) {
            await _delete(_key(wallet, int.parse(index)));
          }
        }
        if (knownIndex != null &&
            !manifest.accounts.containsKey('$knownIndex')) {
          await _delete(_key(wallet, knownIndex));
        }
        for (final network in StellarNetwork.values) {
          final suffix = '${stellarIdentity(wallet)}_${network.networkKey}';
          await _delete('stellar_journal_v1_$suffix');
          await _delete('stellar_journal_archive_v1_$suffix');
        }
        if (manifest.removed || manifest.accounts.isNotEmpty) {
          await _delete(_manifestKey(wallet));
        }
      } finally {
        revoke(wallet);
      }
    });
  }

  Future<void> reset(Future<void> Function() clear) {
    _queue.revokeAll();
    return _queue.run(() => Future.sync(clear).whenComplete(_queue.revokeAll));
  }
}
