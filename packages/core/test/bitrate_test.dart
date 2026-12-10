import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  StreamSettings s(int w, int h, int fps) =>
      StreamSettings.defaults.copyWith(width: w, height: h, fps: fps);

  test('1080p30 leaves headroom on a LAN', () {
    final b = targetBitrateBps(s(1920, 1080, 30));
    expect(b, inInclusiveRange(8000000, 12000000));
  });

  test('exact values for common modes', () {
    expect(targetBitrateBps(s(1920, 1080, 30)), 9331200);
    expect(targetBitrateBps(s(3840, 2160, 60)), 74649600);
  });

  test('scales with pixels and fps', () {
    expect(targetBitrateBps(s(3840, 2160, 60)),
        greaterThan(targetBitrateBps(s(1920, 1080, 60))));
    expect(targetBitrateBps(s(1920, 1080, 60)),
        greaterThan(targetBitrateBps(s(1920, 1080, 30))));
  });

  test('is clamped to 100 Mbit/s and at least 1 Mbit/s', () {
    expect(targetBitrateBps(s(7680, 4320, 120)), 100000000);
    expect(targetBitrateBps(s(320, 240, 2)), 1000000);
  });
}
