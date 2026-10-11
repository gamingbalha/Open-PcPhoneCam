import 'dart:convert';
import 'dart:math';

import '../crypto/srp.dart';

abstract interface class KeyValueStore {
  String? read(String key);
  Future<void> write(String key, String value);
}

class MemoryKeyValueStore implements KeyValueStore {
  final _map = <String, String>{};
  @override
  String? read(String key) => _map[key];
  @override
  Future<void> write(String key, String value) async => _map[key] = value;
}

class TrustedEntry {
  TrustedEntry(this.id, this.label, this.verifier);
  final String id;
  final String label;
  final SrpVerifier verifier;

  Map<String, Object?> toJson() => {
        'id': id,
        'label': label,
        'salt': bytesToHex(verifier.salt),
        'v': toHex(verifier.verifier),
      };

  factory TrustedEntry.fromJson(Map<String, Object?> j) => TrustedEntry(
        j['id']! as String,
        j['label']! as String,
        SrpVerifier(hexToBytes(j['salt']! as String), fromHex(j['v']! as String)),
      );
}

class TrustedStore {
  TrustedStore(this._kv) {
    // Corrupted persisted data must never prevent startup: start empty and
    // keep whatever entries are valid.
    try {
      final raw = _kv.read(_key);
      if (raw != null) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final e in decoded) {
            try {
              final entry = TrustedEntry.fromJson(
                  (e as Map).cast<String, Object?>());
              _entries[entry.id] = entry;
            } catch (_) {
              // skip invalid entry
            }
          }
        }
      }
    } catch (_) {
      _entries.clear();
    }
  }

  static const _key = 'trusted_entries';
  final KeyValueStore _kv;
  final _entries = <String, TrustedEntry>{};

  List<TrustedEntry> get entries => List.unmodifiable(_entries.values);

  /// Next unused `PC N` label (max existing numeric suffix + 1).
  String nextLabel() {
    var max = 0;
    final re = RegExp(r'^PC (\d+)$');
    for (final e in _entries.values) {
      final m = re.firstMatch(e.label);
      if (m == null) continue;
      final n = int.tryParse(m.group(1)!) ?? 0;
      if (n > max) max = n;
    }
    return 'PC ${max + 1}';
  }

  SrpVerifier? lookup(String id) => _entries[id]?.verifier;

  Future<({String id, String secret})> add(String label) async {
    final r = Random.secure();
    String rnd(int n) => bytesToHex(List.generate(n, (_) => r.nextInt(256)));
    final id = rnd(8);
    final secret = rnd(32);
    _entries[id] = TrustedEntry(id, label, createSrpVerifier(secret));
    await _persist();
    return (id: id, secret: secret);
  }

  Future<void> remove(String id) async {
    _entries.remove(id);
    await _persist();
  }

  Future<void> _persist() => _kv.write(
      _key, jsonEncode([for (final e in _entries.values) e.toJson()]));
}
