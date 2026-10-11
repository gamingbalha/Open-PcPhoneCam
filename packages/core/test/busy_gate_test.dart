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

  test('gate stays busy for the whole media lifetime, not just signaling',
      () async {
    final gate = BusyGate();
    final lifetime = Completer<void>();
    var runs = 0;
    final (a1, _) = MemoryChannel.pair();
    final signalingDone = Completer<void>();
    final first = gate.run(a1, () async {
      runs++;
      signalingDone.complete(); // signaling finished early
      await lifetime.future; // media session still alive
    });
    await signalingDone.future;
    await Future<void>.delayed(Duration.zero);
    expect(gate.isBusy, isTrue);

    final (a2, b2) = MemoryChannel.pair();
    await gate.run(a2, () async {
      runs++;
    });
    expect(runs, 1);
    final msg = await b2.receive();
    expect(msg, isA<AuthFail>());
    expect((msg as AuthFail).reason, 'busy');
    // exactly once: the channel is closed after the single refusal
    await expectLater(b2.receive(), throwsA(anything));

    lifetime.complete();
    await first;
    expect(gate.isBusy, isFalse);

    final (a3, _) = MemoryChannel.pair();
    await gate.run(a3, () async {
      runs++;
    });
    expect(runs, 2);
  });
}
