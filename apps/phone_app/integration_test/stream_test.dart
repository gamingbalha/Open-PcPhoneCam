// Real phone app, real camera and real WebRTC; the receiver runs on the same
// device. Unit tests cannot see the native side, so run this after touching
// capture code or updating flutter_webrtc:
//   flutter test integration_test -d <device id>
// Use an emulator: the run uninstalls the app and its data afterwards.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:pcphonecam_core/webrtc.dart';
import 'package:phone_app/home_screen.dart';
import 'package:phone_app/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('frames arrive unrotated and in the requested size',
      (tester) async {
    await app.main();
    await tester.pumpAndSettle();
    final phone = tester.widget<HomeScreen>(find.byType(HomeScreen)).controller;
    final pc = WebRtcReceiverTransport();
    addTearDown(() async {
      await pc.dispose();
      await phone.stopStreaming();
      await SystemChrome.setPreferredOrientations([]);
    });
    RTCVideoValue video() => (pc.buildVideoView(quarterTurns: 0)
            as ValueListenableBuilder<RTCVideoValue>)
        .valueListenable
        .value;

    // Exact size: when WebRTC takes the network for slow it sends a smaller
    // picture, and needs longer than this deadline to grow it again.
    Future<void> expectFrames(String what, int width, int height) async {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      bool ok() =>
          video().width == width &&
          video().height == height &&
          video().rotation == 0;
      while (!ok() && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      final v = video();
      debugPrint('STREAMTEST $what: ${v.width}x${v.height} rot=${v.rotation}');
      expect(ok(), isTrue,
          reason: '$what: got ${v.width}x${v.height} rotation ${v.rotation}, '
              'wanted ${width}x$height rotation 0');
    }

    Future<void> startAndConnect() async {
      await phone.startStreaming();
      await pc.connect(
          PhoneEndpoint(
              name: 'self',
              deviceId: 'self',
              host: '127.0.0.1',
              port: phone.port!),
          credentialId: pinCredentialId,
          secret: phone.pin);
    }

    await startAndConnect();
    final first = phone.settings;
    await expectFrames('start', first.width, first.height);

    // Turning the screen must not turn the picture.
    for (final o in DeviceOrientation.values) {
      await SystemChrome.setPreferredOrientations([o]);
      await tester.pump(const Duration(seconds: 2));
      await expectFrames('screen ${o.name}', first.width, first.height);
    }

    // A new size on the camera that is already open, then the other camera.
    for (final facing in [CameraFacing.back, CameraFacing.front]) {
      final modes = phone.caps.modesFor(facing);
      for (final aspect in [4 / 3, 16 / 9]) {
        final fit = modes.where((m) => (m.width / m.height - aspect).abs() < 0.01);
        if (fit.isEmpty) continue;
        final m = fit.first;
        await pc.requestSettings(phone.settings.copyWith(
            camera: facing,
            width: m.width,
            height: m.height,
            fps: m.maxFps < 30 ? m.maxFps : 30));
        await expectFrames(
            '${facing.name} ${m.width}x${m.height}', m.width, m.height);
      }
    }

    // Every start creates a new foreground service engine; go back to the
    // first camera so the new session's frames differ from the last ones.
    await pc.disconnect();
    await phone.update(phone.settings.copyWith(
        camera: CameraFacing.back,
        width: first.width,
        height: first.height,
        fps: first.fps));
    await phone.stopStreaming();
    await startAndConnect();
    await expectFrames('restart', first.width, first.height);
  });
}
