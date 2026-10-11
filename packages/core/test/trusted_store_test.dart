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
}
