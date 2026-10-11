import 'dart:convert';

import 'package:pcphonecam_core/pcphonecam_core.dart';

class RememberedPhones {
  RememberedPhones(this._kv);

  static const _key = 'remembered_phones';
  final KeyValueStore _kv;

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
    return _kv.write(_key, jsonEncode(all));
  }

  Future<void> forget(String deviceId) {
    final all = _load()..remove(deviceId);
    return _kv.write(_key, jsonEncode(all));
  }
}
