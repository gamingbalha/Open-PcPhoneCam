import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:pc_app/remembered_phones.dart';

void main() {
  test('save, lookup, forget', () async {
    final r = RememberedPhones(MemoryKeyValueStore());
    expect(r.lookup('phone-1'), isNull);
    await r.save('phone-1', 'tok-id', 'tok-secret');
    expect(r.lookup('phone-1')!.id, 'tok-id');
    expect(r.lookup('phone-1')!.secret, 'tok-secret');
    await r.forget('phone-1');
    expect(r.lookup('phone-1'), isNull);
  });

  test('persists through the key-value store', () async {
    final kv = MemoryKeyValueStore();
    await RememberedPhones(kv).save('p', 'i', 's');
    expect(RememberedPhones(kv).lookup('p')!.secret, 's');
  });

  test('corrupt stored JSON is treated as empty and can be overwritten',
      () async {
    final kv = MemoryKeyValueStore();
    await kv.write('remembered_phones', '{not json');
    final r = RememberedPhones(kv);
    expect(r.lookup('p'), isNull);
    await r.save('p', 'i', 's');
    expect(r.lookup('p')!.id, 'i');
  });

  test('entry with wrong shape is treated as missing', () async {
    final kv = MemoryKeyValueStore();
    await kv.write('remembered_phones', '{"p": {"id": 1}}');
    expect(RememberedPhones(kv).lookup('p'), isNull);
  });
}
