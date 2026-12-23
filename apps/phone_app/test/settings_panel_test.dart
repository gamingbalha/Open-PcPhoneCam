import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:phone_app/settings_panel.dart';

void main() {
  final caps = CameraCapabilities({
    CameraFacing.back: [
      const CameraMode(3840, 2160, 60),
      const CameraMode(1920, 1080, 120),
    ],
    CameraFacing.front: [const CameraMode(1280, 720, 30)],
  });

  testWidgets('offers only supported resolutions for the selected camera',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsPanel(
          settings: StreamSettings.defaults.copyWith(
              width: 3840, height: 2160, fps: 30, camera: CameraFacing.back),
          caps: caps,
          onChanged: (_) {},
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('resolution')));
    await tester.pumpAndSettle();
    expect(find.text('3840×2160').last, findsOneWidget);
    expect(find.text('1920×1080').last, findsOneWidget);
    expect(find.text('1280×720'), findsNothing); // front-camera only
  });

  testWidgets('audio toggle reports the new settings', (tester) async {
    StreamSettings? changed;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsPanel(
          settings: StreamSettings.defaults.copyWith(
              width: 1920, height: 1080, fps: 30),
          caps: caps,
          onChanged: (s) => changed = s,
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('audio')));
    expect(changed!.audioEnabled, isFalse);
  });

  Widget host(StreamSettings s, ValueChanged<StreamSettings> cb) =>
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SettingsPanel(settings: s, caps: caps, onChanged: cb),
          ),
        ),
      );

  testWidgets('fps options never exceed the selected mode max', (tester) async {
    await tester.pumpWidget(host(
        StreamSettings.defaults.copyWith(
            width: 3840, height: 2160, fps: 30, camera: CameraFacing.back),
        (_) {}));
    await tester.tap(find.byKey(const Key('fps')));
    await tester.pumpAndSettle();
    expect(find.text('60 fps'), findsOneWidget);
    expect(find.text('90 fps'), findsNothing);
    expect(find.text('120 fps'), findsNothing);
  });

  testWidgets('switching camera picks a valid mode and clamps fps',
      (tester) async {
    StreamSettings? changed;
    await tester.pumpWidget(host(
        StreamSettings.defaults.copyWith(
            width: 1920, height: 1080, fps: 120, camera: CameraFacing.back),
        (s) => changed = s));
    await tester.tap(find.byKey(const Key('camera')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('front').last);
    await tester.pumpAndSettle();
    expect(changed!.camera, CameraFacing.front);
    expect(changed!.width, 1280);
    expect(changed!.height, 720);
    expect(changed!.fps, 30);
    expect(caps.supports(changed!.camera, changed!.width, changed!.height,
        changed!.fps), isTrue);
  });

  testWidgets('switching camera keeps the resolution', (tester) async {
    StreamSettings? changed;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsPanel(
          settings: StreamSettings.defaults,
          caps: CameraCapabilities({
            for (final f in CameraFacing.values)
              f: const [CameraMode(3840, 2160, 30), CameraMode(1920, 1080, 60)],
          }),
          onChanged: (s) => changed = s,
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('camera')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('front').last);
    await tester.pumpAndSettle();
    expect(changed,
        StreamSettings.defaults.copyWith(camera: CameraFacing.front));
  });

  testWidgets('does not throw when current resolution is unsupported',
      (tester) async {
    await tester.pumpWidget(host(
        StreamSettings.defaults.copyWith(
            width: 640, height: 480, fps: 30, camera: CameraFacing.back),
        (_) {}));
    expect(tester.takeException(), isNull);
  });

  testWidgets('fits a 360dp wide phone without overflow', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(padding: const EdgeInsets.all(16), children: [
          SettingsPanel(
            settings: StreamSettings.defaults.copyWith(
                width: 3840,
                height: 2160,
                fps: 30,
                camera: CameraFacing.back,
                orientation: StreamOrientation.landscapeReverse),
            caps: caps,
            onChanged: (_) {},
          ),
        ]),
      ),
    ));
    expect(tester.takeException(), isNull);
  });

  testWidgets('clamped fps snaps to the nearest listed option', (tester) async {
    StreamSettings? changed;
    await tester.pumpWidget(host(
        StreamSettings.defaults.copyWith(
            width: 1920, height: 1080, fps: 45, camera: CameraFacing.back),
        (s) => changed = s));
    await tester.tap(find.byKey(const Key('resolution')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3840×2160').last);
    await tester.pumpAndSettle();
    // 45 is not an option (15,24,30,60); tie between 30 and 60 goes lower.
    expect(changed!.fps, 30);
  });

  testWidgets('audio switch is disabled with a caption when mic is denied',
      (tester) async {
    StreamSettings? changed;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsPanel(
          settings: StreamSettings.defaults
              .copyWith(width: 1920, height: 1080, fps: 30),
          caps: caps,
          audioAvailable: false,
          onChanged: (s) => changed = s,
        ),
      ),
    ));
    expect(find.byKey(const Key('audio-caption')), findsOneWidget);
    await tester.tap(find.byKey(const Key('audio')));
    expect(changed, isNull);
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('audio'))).value,
        isFalse);
  });
}
