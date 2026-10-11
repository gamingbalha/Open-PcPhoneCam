import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pcphonecam_core/pcphonecam_core.dart';

/// A store that can report whether its last persist attempt failed.
abstract interface class WriteErrorSource {
  /// The error of the most recent persist attempt, or null if it succeeded.
  Object? get lastWriteError;
}

/// JSON-file backed [KeyValueStore]. Loads synchronously on construction.
///
/// Behaviour:
/// - A corrupt/empty file yields an empty store (a leftover `.tmp` file from a
///   crash is used only if the main file is missing or unreadable).
/// - [write] updates memory first, then persists. Writes are serialized and
///   atomic (write `<path>.tmp`, then rename over the real file). Failures do
///   not throw; they are recorded in [lastWriteError] and in-memory state is
///   kept.
/// - On non-Windows platforms the file is restricted to 0600 and a directory
///   created by this store to 0700. On Windows the per-user AppData ACL is
///   relied upon.
///
/// SECURITY: values (e.g. remembered-phone secrets) are stored in plain text.
/// A later hardening task should move secrets to the OS credential store
/// (flutter_secure_storage).
class JsonFileStore implements KeyValueStore, WriteErrorSource {
  JsonFileStore(this._file) {
    if (!_load(_file)) _load(File('${_file.path}.tmp'));
  }

  final File _file;
  final _data = <String, String>{};
  Future<void> _chain = Future<void>.value();
  Object? _lastWriteError;

  @override
  Object? get lastWriteError => _lastWriteError;

  bool _load(File f) {
    try {
      if (!f.existsSync()) return false;
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! Map) return false;
      decoded.forEach((k, v) {
        if (k is String && v is String) _data[k] = v;
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  String? read(String key) => _data[key];

  @override
  Future<void> write(String key, String value) {
    _data[key] = value;
    final f = _chain.then((_) => _persist());
    _chain = f;
    return f;
  }

  Future<void> _chmod(String mode, String path) async {
    if (Platform.isWindows) return;
    try {
      await Process.run('chmod', [mode, path]);
    } catch (_) {
      // Best effort.
    }
  }

  Future<void> _persist() async {
    try {
      final dir = _file.parent;
      if (!await dir.exists()) {
        await dir.create(recursive: true);
        await _chmod('700', dir.path);
      }
      final tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(jsonEncode(_data), flush: true);
      await _chmod('600', tmp.path);
      try {
        await tmp.rename(_file.path);
      } catch (_) {
        if (await _file.exists()) await _file.delete();
        await tmp.rename(_file.path);
      }
      _lastWriteError = null;
    } catch (e) {
      _lastWriteError = e;
    }
  }
}
