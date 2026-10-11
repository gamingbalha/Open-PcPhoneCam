import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  test('withDeadline passes the value through', () async {
    expect(
        await withDeadline(Future.value(5), const Duration(seconds: 1),
            () => StateError('x')),
        5);
  });

  test('withDeadline throws the supplied error on timeout', () async {
    final never = Completer<int>().future;
    await expectLater(
        withDeadline(never, const Duration(milliseconds: 20),
            () => CameraUnavailableException('hung')),
        throwsA(isA<CameraUnavailableException>()));
  });

  test('sessionFailureReason maps only camera failures', () {
    expect(sessionFailureReason(CameraUnavailableException()),
        'camera_unavailable');
    expect(sessionFailureReason(TimeoutException('x')), isNull);
    expect(sessionFailureReason(StateError('x')), isNull);
  });

  test('timeouts are the documented values', () {
    expect(getUserMediaTimeout, const Duration(seconds: 10));
    expect(sessionSetupTimeout, const Duration(seconds: 30));
    expect(receiverConnectTimeout, const Duration(seconds: 30));
  });

  test('setupDeadlineExpired', () {
    final t0 = DateTime(2026, 1, 1);
    bool exp(int secs, bool connected) => setupDeadlineExpired(
        startedAt: t0,
        now: t0.add(Duration(seconds: secs)),
        connected: connected);
    expect(exp(29, false), isFalse);
    expect(exp(30, false), isTrue);
    expect(exp(120, true), isFalse); // connected in time or not, no teardown
  });

  test('camera_unavailable is terminal for a reconnecting receiver', () {
    expect(isRetryableWhileReconnecting('camera_unavailable'), isFalse);
  });

  test('AuthFail(camera_unavailable) round-trips the wire format', () {
    final m = decodeMessage(encodeMessage(const AuthFail('camera_unavailable')));
    expect(m, isA<AuthFail>());
    expect((m as AuthFail).reason, 'camera_unavailable');
  });
}
