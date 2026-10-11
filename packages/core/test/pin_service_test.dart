import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  test('PIN has the configured digits', () {
    final s = PinService();
    expect(s.pin, matches(RegExp(r'^\d{6}$')));
  });

  test('lockout after maxAttempts and PIN rotates', () {
    var now = DateTime(2026, 1, 1);
    final s = PinService(now: () => now, maxAttempts: 3);
    final old = s.pin;
    s.recordFailure();
    s.recordFailure();
    expect(s.isLockedOut, isFalse);
    s.recordFailure();
    expect(s.isLockedOut, isTrue);
    expect(s.retryAfterSeconds, 60);
    expect(s.pin, isNot(old)); // rotated (6-digit collision odds ~1e-6)
  });

  test('lockout expires', () {
    var now = DateTime(2026, 1, 1);
    final s = PinService(now: () => now, maxAttempts: 1);
    s.recordFailure();
    expect(s.isLockedOut, isTrue);
    now = now.add(const Duration(seconds: 61));
    expect(s.isLockedOut, isFalse);
    expect(s.retryAfterSeconds, isNull);
  });

  test('success resets failure counter', () {
    final s = PinService(maxAttempts: 3);
    s.recordFailure();
    s.recordFailure();
    s.recordSuccess();
    s.recordFailure();
    s.recordFailure();
    expect(s.isLockedOut, isFalse);
  });

  test('verifier matches the PIN', () {
    final s = PinService();
    final client = SrpClientSession(s.pin);
    final server = SrpServerSession(s.verifier);
    server.receiveA(client.A);
    client.receiveB(s.verifier.salt, server.B);
    expect(server.verifyM1(client.m1), isTrue);
  });

  test('rotate changes verifier and notifies', () async {
    final s = PinService();
    final before = s.verifier;
    final fut = s.changes.first;
    s.rotate();
    await fut;
    expect(s.verifier.salt, isNot(before.salt));
  });
}
