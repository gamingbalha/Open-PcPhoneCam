import 'dart:convert';
import 'dart:io';

import 'package:pcphonecam_core/pcphonecam_core.dart';

/// Simple JSON-file backed [KeyValueStore]. Loads synchronously on
/// construction. A corrupt/empty file yields an empty store; write failures
/// are swallowed (in-memory state is kept) so they never crash unrelated flows.
class JsonFileStore implements KeyValueStore {
  JsonFileStore(this._file) {
    try {
      if (_file.existsSync()) {
        final decoded = jsonDecode(_file.readAsStringSync());
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (k is String && v is String) _data[k] = v;
          });
        }
      }
    } catch (_) {
      // Corrupt or unreadable file: start empty rather than crash.
    }
  }

  final File _file;
  final _data = <String, String>{};

  @override
  String? read(String key) => _data[key];

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
    try {
      await _file.parent.create(recursive: true);
      await _file.writeAsString(jsonEncode(_data));
    } catch (_) {
      // Persisting failed (disk full, permissions): keep in-memory state.
    }
  }
}
