import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_app/connect_screen.dart';
import 'package:pc_app/discovery_service.dart';
import 'package:pc_app/pc_controller.dart';
import 'package:pc_app/remembered_phones.dart';
import 'package:pc_app/settings_panel.dart';
import 'package:pc_app/viewer_screen.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:pcphonecam_core/testing.dart';

class _Discovery implements DiscoveryService {
  final c = StreamController<List<PhoneEndpoint>>.broadcast();
  @override
  Stream<List<PhoneEndpoint>> get phones => c.stream;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
}

const phone = PhoneEndpoint(
    name: 'Pixel', deviceId: 'dev-1', host: '10.0.0.5', port: 4242);

void main() {
  test('viewerStatusText covers every state', () {
    expect(viewerStatusText(TransportState.idle, null), 'Disconnected');
    expect(viewerStatusText(TransportState.closed, null), 'Disconnected');
    expect(viewerStatusText(TransportState.connecting, null), 'Connecting…');
    expect(
        viewerStatusText(TransportState.authenticating, null), 'Connecting…');
    expect(viewerStatusText(TransportState.connected, null), isNull);
    expect(
        viewerStatusText(TransportState.reconnecting, null), 'Reconnecting…');
    expect(viewerStatusText(TransportState.failed, null), 'Connection failed');
    expect(viewerStatusText(TransportState.failed, 'Wrong PIN.'), 'Wrong PIN.');
    for (final s in TransportState.values) {
      // exhaustive: must not throw for any enum value
      viewerStatusText(s, 'e');
    }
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

  group('ConnectScreen', () {
    late FakeReceiverTransport t;
    late PcController c;
    late _Discovery d;
    var connected = 0;

    Future<void> pump(WidgetTester tester) async {
      connected = 0;
      t = FakeReceiverTransport();
      d = _Discovery();
      c = PcController(
          transport: t,
          discovery: d,
          remembered: RememberedPhones(MemoryKeyValueStore()));
      await tester.pumpWidget(MaterialApp(
          home: ConnectScreen(controller: c, onConnected: () => connected++)));
      d.c.add([phone]);
      await tester.pump();
    }

    testWidgets('failed connection stays on the screen', (tester) async {
      await pump(tester);
      t.failWith('bad_credentials');
      await tester.tap(find.text('Pixel'));
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, '123456');
      await tester.pump();
      await tester.tap(find.text('Connect with PIN'));
      await tester.pumpAndSettle();
      expect(connected, 0);
      expect(find.text('Wrong PIN.'), findsOneWidget);
    });

    testWidgets('successful connection navigates', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Pixel'));
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, '123456');
      await tester.pump();
      await tester.tap(find.text('Connect with PIN'));
      await tester.pumpAndSettle();
      expect(connected, 1);
    });

    testWidgets('remember is disabled for a manual address', (tester) async {
      await pump(tester);
      final box = find.byType(CheckboxListTile);
      expect(tester.widget<CheckboxListTile>(box).onChanged, isNotNull);
      expect(tester.widget<CheckboxListTile>(box).value, isTrue);
      await tester.enterText(find.byType(TextField).last, '192.168.1.20:4242');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(tester.widget<CheckboxListTile>(box).onChanged, isNull);
      expect(tester.widget<CheckboxListTile>(box).value, isFalse);
      expect(find.text('Remembering needs automatic discovery'),
          findsOneWidget);
    });

    testWidgets('selection tracks discovery updates', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Pixel'));
      await tester.pump();
      // Phone disappears from discovery while still selected: shown as manual.
      d.c.add(const []);
      await tester.pump();
      expect(find.textContaining('(manual)'), findsOneWidget);
    });
  });
}
