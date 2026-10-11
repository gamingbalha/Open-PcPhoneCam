import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  test('add, lookup, persist and remove', () async {
    final kv = MemoryKeyValueStore();
    final store = TrustedStore(kv);
    final g = await store.add('Ben-PC');
    expect(store.lookup(g.id), isNotNull);
    expect(store.entries.single.label, 'Ben-PC');

    // A new store over the same backing data sees the entry.
    final again = TrustedStore(kv);
    expect(again.lookup(g.id), isNotNull);

    // The secret authenticates against the stored verifier.
    final v = again.lookup(g.id)!;
    final c = SrpClientSession(g.secret);
    final s = SrpServerSession(v);
    s.receiveA(c.A);
    c.receiveB(v.salt, s.B);
    expect(s.verifyM1(c.m1), isTrue);

    await again.remove(g.id);
    expect(again.lookup(g.id), isNull);
  });

  test('unknown id returns null', () {
    expect(TrustedStore(MemoryKeyValueStore()).lookup('nope'), isNull);
  });

  test('corrupted persisted data starts empty without throwing', () {
    for (final raw in ['not json at all {{{', '{"a": 1}', '42', '"str"', '[1,2]']) {
      final kv = MemoryKeyValueStore();
      kv.write('trusted_entries', raw);
      expect(TrustedStore(kv).entries, isEmpty, reason: raw);
    }
  });

  test('invalid entries are skipped, valid ones kept', () async {
    final kv = MemoryKeyValueStore();
    final good = TrustedStore(kv);
    final g = await good.add('PC');
    final entries = jsonDecode(kv.read('trusted_entries')!) as List;
    entries.add({'id': 'bad', 'label': 'x', 'salt': 'zz', 'v': 'nothex'});
    entries.add({'id': 5});
    entries.add('junk');
    await kv.write('trusted_entries', jsonEncode(entries));
    final again = TrustedStore(kv);
    expect(again.entries.map((e) => e.id), [g.id]);
    expect(again.lookup('bad'), isNull);
  });

  test('nextLabel is max suffix + 1 so labels stay unique after revoke',
      () async {
    final store = TrustedStore(MemoryKeyValueStore());
    expect(store.nextLabel(), 'PC 1');
    final a = await store.add(store.nextLabel());
    await store.add(store.nextLabel());
    expect(store.entries.map((e) => e.label), ['PC 1', 'PC 2']);
    await store.remove(a.id);
    await store.add(store.nextLabel());
    expect(store.entries.map((e) => e.label), ['PC 2', 'PC 3']);
  });
}
