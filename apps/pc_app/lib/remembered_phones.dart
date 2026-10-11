import 'dart:convert';

import 'package:pcphonecam_core/pcphonecam_core.dart';

import 'file_store.dart';

/// Remembered phone credentials, persisted through a [KeyValueStore].
///
/// SECURITY: secrets are stored as plain JSON in the backing store. A later
/// hardening task should move them to the OS credential store
/// (flutter_secure_storage).
class RememberedPhones {
  RememberedPhones(this._kv);

  static const _key = 'remembered_phones';
  final KeyValueStore _kv;
  bool _lastSaveFailed = false;

  /// True if the most recent [save] or [forget] could not be persisted
  /// (in-memory state may still hold the value). The UI can use this to say
  /// "couldn't save".
  bool get lastSaveFailed => _lastSaveFailed;

  /// Loads the stored map; corrupt or wrongly shaped data is treated as empty.
  Map<String, Map<String, String>> _load() {
    final raw = _kv.read(_key);
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, Map<String, String>>{};
      decoded.forEach((k, v) {
        if (k is! String || v is! Map) return;
        final id = v['id'];
        final secret = v['secret'];
        if (id is String && secret is String) {
          out[k] = {'id': id, 'secret': secret};
        }
      });
      return out;
    } catch (_) {
      return {};
    }
  }

  ({String id, String secret})? lookup(String deviceId) {
    final e = _load()[deviceId];
    if (e == null) return null;
    return (id: e['id']!, secret: e['secret']!);
  }

  Future<void> save(String deviceId, String id, String secret) {
    final all = _load();
    all[deviceId] = {'id': id, 'secret': secret};
    return _persist(all);
  }

  Future<void> forget(String deviceId) {
    final all = _load()..remove(deviceId);
    return _persist(all);
  }

  Future<void> _persist(Map<String, Map<String, String>> all) async {
    try {
      await _kv.write(_key, jsonEncode(all));
      final Object kv = _kv;
      _lastSaveFailed = kv is WriteErrorSource && kv.lastWriteError != null;
    } catch (_) {
      _lastSaveFailed = true;
    }
  }
}
