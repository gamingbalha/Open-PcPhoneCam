import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  test('StreamSettings JSON round trip', () {
    const s = StreamSettings(
      width: 3840,
      height: 2160,
      fps: 60,
      camera: CameraFacing.front,
      orientation: StreamOrientation.portraitReverse,
      audioEnabled: false,
    );
    expect(StreamSettings.fromJson(s.toJson()), s);
  });

  test('copyWith changes only given fields', () {
    final s = StreamSettings.defaults.copyWith(fps: 60);
    expect(s.fps, 60);
    expect(s.width, StreamSettings.defaults.width);
  });

  test('quarterTurns make the sensor image upright however it is mounted', () {
    // Android's own formula (CaptureRequest.JPEG_ORIENTATION): sensor angle
    // plus device angle, minus for the front camera. A device angle of 270
    // means the right side of the phone, with the buttons, is up.
    const deviceAngle = {
      StreamOrientation.portrait: 0,
      StreamOrientation.landscape: 270,
      StreamOrientation.portraitReverse: 180,
      StreamOrientation.landscapeReverse: 90,
    };
    for (final MapEntry(key: o, value: angle) in deviceAngle.entries) {
      int degrees(CameraFacing c) =>
          StreamSettings.defaults.copyWith(camera: c, orientation: o)
              .quarterTurns *
          90;
      expect(degrees(CameraFacing.back), (90 + angle) % 360, reason: '$o');
      expect(degrees(CameraFacing.front), (270 - angle) % 360, reason: '$o');
    }
  });

  test('CameraCapabilities.supports respects maxFps', () {
    final caps = CameraCapabilities({
      CameraFacing.back: [const CameraMode(3840, 2160, 60)],
    });
    expect(caps.supports(CameraFacing.back, 3840, 2160, 60), isTrue);
    expect(caps.supports(CameraFacing.back, 3840, 2160, 120), isFalse);
    expect(caps.supports(CameraFacing.front, 3840, 2160, 30), isFalse);
    expect(caps.supports(CameraFacing.back, 7680, 4320, 24), isFalse);
  });

  test('fromPlatform merges duplicate sizes keeping max fps', () {
    final caps = CameraCapabilities.fromPlatform({
      'back': [
        {'width': 1920, 'height': 1080, 'maxFps': 30},
        {'width': 1920, 'height': 1080, 'maxFps': 60},
        {'width': 1280, 'height': 720, 'maxFps': 30},
      ],
    });
    expect(caps.modesFor(CameraFacing.back).length, 2);
    expect(caps.supports(CameraFacing.back, 1920, 1080, 60), isTrue);
  });

  test('CameraCapabilities JSON round trip', () {
    final caps = CameraCapabilities({
      CameraFacing.front: [const CameraMode(1280, 720, 30)],
      CameraFacing.back: [const CameraMode(1920, 1080, 60)],
    });
    final back = CameraCapabilities.fromJson(caps.toJson());
    expect(back.supports(CameraFacing.front, 1280, 720, 30), isTrue);
    expect(back.supports(CameraFacing.back, 1920, 1080, 60), isTrue);
  });
}
