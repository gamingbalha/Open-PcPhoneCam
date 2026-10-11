import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  final loaded = CameraCapabilities({
    CameraFacing.back: [const CameraMode(1920, 1080, 30)],
  });

  test('empty capabilities are loaded', () async {
    var calls = 0;
    final r = await ensureCapabilities(CameraCapabilities({}), () async {
      calls++;
      return loaded;
    });
    expect(r, same(loaded));
    expect(calls, 1);
  });

  test('non-empty capabilities do not call load', () async {
    final r = await ensureCapabilities(loaded, () async {
      fail('must not load');
    });
    expect(r, same(loaded));
  });
}
