import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:pcphonecam_core/testing.dart';

void main() {
  test('second client is refused while first session runs (review focus 5)',
      () async {
    final gate = BusyGate();
    final release = Completer<void>();
    final (a1, _) = MemoryChannel.pair();
    final first = gate.run(a1, () => release.future);
    expect(gate.isBusy, isTrue);

    final (a2, b2) = MemoryChannel.pair();
    await gate.run(a2, () async => fail('must not run'));
    final msg = await b2.receive();
    expect(msg, isA<AuthFail>());
    expect((msg as AuthFail).reason, 'busy');

    release.complete();
    await first;
    expect(gate.isBusy, isFalse);
  });

  test('gate frees even when the session throws', () async {
    final gate = BusyGate();
    final (a, _) = MemoryChannel.pair();
    await gate.run(a, () async => throw StateError('boom'));
    expect(gate.isBusy, isFalse);
  });
}
