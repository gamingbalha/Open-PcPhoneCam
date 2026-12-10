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

  test('quarterTurns per orientation', () {
    // Frames arrive upright for a phone on its side, top pointing left.
    expect(StreamOrientation.landscape.quarterTurns, 0);
    expect(StreamOrientation.portrait.quarterTurns, 1);
    expect(StreamOrientation.landscapeReverse.quarterTurns, 2);
    expect(StreamOrientation.portraitReverse.quarterTurns, 3);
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
