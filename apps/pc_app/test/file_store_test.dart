import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pc_app/file_store.dart';
import 'package:pc_app/remembered_phones.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('jfs'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('persists across instances', () async {
    final f = File('${dir.path}/sub/store.json');
    await JsonFileStore(f).write('a', 'b');
    expect(JsonFileStore(f).read('a'), 'b');
  });

  test('two quick writes both persist', () async {
    final f = File('${dir.path}/store.json');
    final s = JsonFileStore(f);
    final w1 = s.write('a', '1');
    final w2 = s.write('b', '2');
    await Future.wait([w1, w2]);
    final again = JsonFileStore(f);
    expect(again.read('a'), '1');
    expect(again.read('b'), '2');
    expect(s.lastWriteError, isNull);
    expect(File('${f.path}.tmp').existsSync(), isFalse);
  });

  test('corrupt or empty file yields empty store', () {
    final f = File('${dir.path}/store.json')..writeAsStringSync('{oops');
    expect(JsonFileStore(f).read('a'), isNull);
    f.writeAsStringSync('');
    expect(JsonFileStore(f).read('a'), isNull);
  });

  test('leftover .tmp from a crash does not break loading', () {
    final f = File('${dir.path}/store.json')..writeAsStringSync('{"a":"ok"}');
    File('${f.path}.tmp').writeAsStringSync('{"a":"par');
    expect(JsonFileStore(f).read('a'), 'ok');
  });

  test('write failure sets lastWriteError, keeps memory, clears on success',
      () async {
    // Parent path is a file, so creating the directory fails.
    final blocker = File('${dir.path}/blocker')..writeAsStringSync('x');
    final s = JsonFileStore(File('${blocker.path}/store.json'));
    await s.write('a', 'b');
    expect(s.lastWriteError, isNotNull);
    expect(s.read('a'), 'b');

    final ok = JsonFileStore(File('${dir.path}/good.json'));
    await ok.write('a', 'b');
    expect(ok.lastWriteError, isNull);
  });

  test('RememberedPhones exposes lastSaveFailed', () async {
    final blocker = File('${dir.path}/blocker')..writeAsStringSync('x');
    final bad = RememberedPhones(JsonFileStore(File('${blocker.path}/s.json')));
    await bad.save('p', 'i', 's');
    expect(bad.lastSaveFailed, isTrue);
    expect(bad.lookup('p')!.id, 'i');

    final good = RememberedPhones(JsonFileStore(File('${dir.path}/g.json')));
    await good.save('p', 'i', 's');
    expect(good.lastSaveFailed, isFalse);
  });
}
