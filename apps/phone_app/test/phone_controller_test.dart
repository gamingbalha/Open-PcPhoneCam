import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:phone_app/advertiser.dart';
import 'package:phone_app/camera_capabilities_source.dart';
import 'package:phone_app/phone_controller.dart';

class _FakeSender implements SenderTransport {
  final _s = StreamController<TransportState>.broadcast();
  final _c = StreamController<StreamSettings>.broadcast();
  bool started = false;
  StreamSettings _settings = StreamSettings.defaults;
  @override
  Stream<TransportState> get state => _s.stream;
  @override
  TransportState get currentState => TransportState.idle;
  @override
  StreamSettings get settings => _settings;
  @override
  Stream<StreamSettings> get settingsChanges => _c.stream;
  @override
  Future<int> start() async {
    started = true;
    return 4242;
  }
  @override
  Future<void> stop() async => started = false;
  @override
  Future<void> applySettings(StreamSettings s) async {
    _settings = s;
    _c.add(s);
  }
  @override
  Future<void> dispose() async {}
}

class _FakeCaps implements CameraCapabilitiesSource {
  @override
  Future<CameraCapabilities> load() async => CameraCapabilities({
        CameraFacing.back: [const CameraMode(1920, 1080, 60)],
      });
}

class _FakeAdvertiser implements Advertiser {
  int? port;
  String? deviceId;
  bool failRegister = false;
  @override
  Future<void> register(
      {required String name, required String deviceId, required int port}) async {
    if (failRegister) throw StateError('mdns failed');
    this.port = port;
    this.deviceId = deviceId;
  }
  @override
  Future<void> unregister() async => port = null;
}

void main() {
  test('startStreaming starts transport and advertises its port', () async {
    final t = _FakeSender();
    final adv = _FakeAdvertiser();
    final c = PhoneController(
      transport: t,
      pin: PinService(),
      trusted: TrustedStore(MemoryKeyValueStore()),
      capabilities: _FakeCaps(),
      advertiser: adv,
      deviceId: 'dev-1',
      deviceName: 'Test Phone',
    );
    await c.startStreaming();
    expect(c.streaming, isTrue);
    expect(adv.port, 4242);
    expect(adv.deviceId, 'dev-1');
    await c.stopStreaming();
    expect(c.streaming, isFalse);
    expect(adv.port, isNull);
  });

  test('update applies only supported settings', () async {
    final t = _FakeSender();
    final c = PhoneController(
      transport: t,
      pin: PinService(),
      trusted: TrustedStore(MemoryKeyValueStore()),
      capabilities: _FakeCaps(),
      advertiser: _FakeAdvertiser(),
      deviceId: 'd',
      deviceName: 'n',
    );
    await c.startStreaming();
    await c.update(StreamSettings.defaults.copyWith(fps: 60));
    expect(t.settings.fps, 60);
    await c.update(StreamSettings.defaults.copyWith(width: 7680, height: 4320));
    expect(t.settings.width, 1920); // unsupported request ignored
  });

  test('revoke removes a trusted PC', () async {
    final store = TrustedStore(MemoryKeyValueStore());
    final g = await store.add('PC');
    final c = PhoneController(
      transport: _FakeSender(),
      pin: PinService(),
      trusted: store,
      capabilities: _FakeCaps(),
      advertiser: _FakeAdvertiser(),
      deviceId: 'd',
      deviceName: 'n',
    );
    await c.revoke(g.id);
    expect(c.trustedPcs, isEmpty);
  });

  test('failed start rolls back and leaves streaming false', () async {
    final t = _FakeSender();
    final adv = _FakeAdvertiser()..failRegister = true;
    final c = PhoneController(
      transport: t,
      pin: PinService(),
      trusted: TrustedStore(MemoryKeyValueStore()),
      capabilities: _FakeCaps(),
      advertiser: adv,
      deviceId: 'd',
      deviceName: 'n',
    );
    await expectLater(c.startStreaming(), throwsStateError);
    expect(c.streaming, isFalse);
    expect(t.started, isFalse);
    expect(adv.port, isNull);
  });
}
