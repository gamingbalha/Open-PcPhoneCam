import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:phone_app/camera_capabilities_source.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('parses and merges the platform payload', () async {
    const channel = MethodChannel('dev.pcphonecam/camera');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getCapabilities');
      return {
        'back': [
          {'width': 3840, 'height': 2160, 'maxFps': 30},
          {'width': 3840, 'height': 2160, 'maxFps': 60},
        ],
        'front': [
          {'width': 1920, 'height': 1080, 'maxFps': 30},
        ],
      };
    });
    final caps = await PlatformCameraCapabilitiesSource().load();
    expect(caps.supports(CameraFacing.back, 3840, 2160, 60), isTrue);
    expect(caps.supports(CameraFacing.front, 1920, 1080, 30), isTrue);
    expect(caps.supports(CameraFacing.front, 3840, 2160, 30), isFalse);
  });
}
