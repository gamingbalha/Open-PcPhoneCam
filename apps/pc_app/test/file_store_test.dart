import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pc_app/file_store.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('jfs'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('persists across instances', () async {
    final f = File('${dir.path}/sub/store.json');
    await JsonFileStore(f).write('a', 'b');
    expect(JsonFileStore(f).read('a'), 'b');
  });

  test('corrupt or empty file yields empty store', () {
    final f = File('${dir.path}/store.json')..writeAsStringSync('{oops');
    expect(JsonFileStore(f).read('a'), isNull);
    f.writeAsStringSync('');
    expect(JsonFileStore(f).read('a'), isNull);
  });

  test('write failure keeps in-memory state and does not throw', () async {
    // Parent path is a file, so creating the directory fails.
    final blocker = File('${dir.path}/blocker')..writeAsStringSync('x');
    final s = JsonFileStore(File('${blocker.path}/store.json'));
    await s.write('a', 'b');
    expect(s.read('a'), 'b');
  });
}
