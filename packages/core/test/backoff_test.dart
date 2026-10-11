import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  test('steps up then stays at the last step', () {
    final b = Backoff(steps: const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 5),
    ]);
    expect(b.next(), const Duration(seconds: 1));
    expect(b.next(), const Duration(seconds: 2));
    expect(b.next(), const Duration(seconds: 5));
    expect(b.next(), const Duration(seconds: 5));
  });

  test('reset starts over', () {
    final b = Backoff();
    final first = b.next();
    b.next();
    b.reset();
    expect(b.next(), first);
  });

  test('empty steps are rejected', () {
    expect(() => Backoff(steps: const []), throwsA(isA<AssertionError>()));
  });
}
