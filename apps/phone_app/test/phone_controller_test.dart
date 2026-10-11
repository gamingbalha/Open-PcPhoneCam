import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:phone_app/advertiser.dart';
import 'package:phone_app/camera_capabilities_source.dart';
import 'package:phone_app/foreground.dart';
import 'package:phone_app/phone_controller.dart';

/// Mirrors the real WebRtcSenderTransport contract: capabilities are loaded
/// lazily and applySettings throws ArgumentError('unsupported_mode').
class _FakeSender implements SenderTransport {
  Future<CameraCapabilities> Function() load = _FakeCaps().load;
  CameraCapabilities _caps = CameraCapabilities({});
  bool failApply = false;
  int startCalls = 0;
  int stopCalls = 0;
  Completer<void>? startGate;
  bool failStop = false;
  final _s = StreamController<TransportState>.broadcast();
  final _c = StreamController<StreamSettings>.broadcast();
  bool started = false;
  final endedSessions = <String>[];
  final _errors = StreamController<String>.broadcast();
  void emitSessionError(String r) {
    lastSessionError = r;
    _errors.add(r);
  }
  @override
  String? lastSessionError;
  @override
  Stream<String> get sessionErrors => _errors.stream;
  @override
  Future<void> endSessionFor(String credentialId) async =>
      endedSessions.add(credentialId);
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
    startCalls++;
    await startGate?.future;
    started = true;
    return 4242;
  }
  @override
  Future<void> stop() async {
    stopCalls++;
    started = false;
    if (failStop) throw StateError('stop failed');
  }
  @override
  Future<void> applySettings(StreamSettings s) async {
    if (failApply) throw StateError('boom');
    _caps = await ensureCapabilities(_caps, load);
    final reason = validateRequest(_caps, s);
    if (reason != null) throw ArgumentError(reason);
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
  Future<void> unregister() async {
    unregisterCalls++;
    port = null;
  }
  int unregisterCalls = 0;
}

class _FakeForeground implements ForegroundController {
  int starts = 0;
  int stops = 0;
  final micFlags = <bool>[];
  @override
  Future<void> start({required bool microphone}) async {
    starts++;
    micFlags.add(microphone);
  }
  @override
  Future<void> stop() async => stops++;
}

class _FixedCaps implements CameraCapabilitiesSource {
  _FixedCaps(this.caps);
  final CameraCapabilities caps;
  @override
  Future<CameraCapabilities> load() async => caps;
}

PhoneController _make({
  SenderTransport? t,
  Advertiser? adv,
  ForegroundController? fg,
  CameraCapabilitiesSource? caps,
  Future<PermissionResult> Function()? perms,
  Future<List<String>> Function()? addresses,
}) {
  final transport = t ?? _FakeSender();
  if (transport is _FakeSender && caps != null) transport.load = caps.load;
  return PhoneController(
      transport: transport,
      pin: PinService(),
      trusted: TrustedStore(MemoryKeyValueStore()),
      capabilities: caps ?? _FakeCaps(),
      advertiser: adv ?? _FakeAdvertiser(),
      deviceId: 'd',
      deviceName: 'n',
      foreground: fg,
      ensurePermissions: perms,
      addressLookup: addresses ?? () async => const [],
    );
}

void main() {
  test('port and addresses are exposed while streaming only', () async {
    final c = _make(addresses: () async => ['192.168.1.5']);
    expect(c.port, isNull);
    expect(c.addresses, isEmpty);
    await c.startStreaming();
    expect(c.port, 4242);
    expect(c.addresses, ['192.168.1.5']);
    await c.stopStreaming();
    expect(c.port, isNull);
    expect(c.addresses, isEmpty);
  });

  test('address lookup failure yields empty list and still streams', () async {
    final c = _make(addresses: () async => throw StateError('no net'));
    await c.startStreaming();
    expect(c.streaming, isTrue);
    expect(c.addresses, isEmpty);
  });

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

  test('double startStreaming starts the transport only once', () async {
    final t = _FakeSender()..startGate = Completer<void>();
    final c = _make(t: t);
    final first = c.startStreaming();
    final second = c.startStreaming(); // double tap while in flight
    await Future<void>.delayed(Duration.zero);
    t.startGate!.complete();
    await Future.wait([first, second]);
    expect(t.startCalls, 1);
    expect(c.streaming, isTrue);
    await c.startStreaming(); // already streaming: no-op
    expect(t.startCalls, 1);
  });

  test('double stopStreaming does not stop twice', () async {
    final t = _FakeSender();
    final c = _make(t: t);
    await c.startStreaming();
    await Future.wait([c.stopStreaming(), c.stopStreaming()]);
    expect(t.stopCalls, 1);
    expect(c.streaming, isFalse);
  });

  test('stopStreaming while start is in flight is ignored', () async {
    final t = _FakeSender()..startGate = Completer<void>();
    final c = _make(t: t);
    final start = c.startStreaming();
    await Future<void>.delayed(Duration.zero);
    await c.stopStreaming();
    t.startGate!.complete();
    await start;
    expect(c.streaming, isTrue);
    expect(t.started, isTrue);
  });

  test('no notifyListeners after dispose', () async {
    final t = _FakeSender()..startGate = Completer<void>();
    final c = _make(t: t);
    final start = c.startStreaming();
    await Future<void>.delayed(Duration.zero);
    c.dispose();
    t.startGate!.complete();
    await start; // would throw if notifyListeners ran after dispose
  });

  test('stopStreaming runs every step even if one fails, then rethrows',
      () async {
    final t = _FakeSender();
    final adv = _FakeAdvertiser();
    final fg = _FakeForeground();
    final c = _make(t: t, adv: adv, fg: fg);
    await c.startStreaming();
    t.failStop = true;
    await expectLater(c.stopStreaming(), throwsStateError);
    expect(c.streaming, isFalse);
    expect(adv.unregisterCalls, 1);
    expect(fg.stops, 1);
  });

  CameraCapabilities only4k() => CameraCapabilities({
        CameraFacing.back: [const CameraMode(3840, 2160, 30)],
      });

  test('unsupported defaults snap to a supported mode after preload',
      () async {
    final t = _FakeSender();
    final c = _make(t: t, caps: _FixedCaps(only4k()));
    await Future<void>.delayed(Duration.zero);
    expect(t.settings.width, 3840);
    expect(t.settings.height, 2160);
    expect(t.settings.fps, 30);
    // A toggle after the snap is applied, not silently dropped.
    final ok = await c.update(t.settings.copyWith(audioEnabled: false));
    expect(ok, isTrue);
    expect(t.settings.audioEnabled, isFalse);
  });

  test('snap switches camera when the selected one has no modes', () async {
    final t = _FakeSender();
    _make(
        t: t,
        caps: _FixedCaps(CameraCapabilities({
          CameraFacing.front: [const CameraMode(1280, 720, 60)],
        })));
    await Future<void>.delayed(Duration.zero);
    expect(t.settings.camera, CameraFacing.front);
    expect(t.settings.width, 1280);
    expect(t.settings.fps, 30);
  });

  test('empty caps leave settings untouched', () async {
    final t = _FakeSender();
    final before = t.settings;
    final c = _make(t: t, caps: _FixedCaps(CameraCapabilities({})));
    await Future<void>.delayed(Duration.zero);
    expect(t.settings.width, before.width);
    expect(t.settings.fps, before.fps);
    expect(await c.update(before), isFalse);
  });

  test('startStreaming snaps unsupported settings too', () async {
    final t = _FakeSender();
    final c = _make(t: t, caps: _FixedCaps(only4k()));
    await c.startStreaming();
    expect(t.settings.width, 3840);
  });

  test('failed start sets lastError; success clears it', () async {
    final adv = _FakeAdvertiser()..failRegister = true;
    final c = _make(adv: adv);
    await c.toggle(); // does not throw
    expect(c.streaming, isFalse);
    expect(c.lastError, contains('mdns failed'));
    adv.failRegister = false;
    await c.toggle();
    expect(c.streaming, isTrue);
    expect(c.lastError, isNull);
  });

  test('denied camera permission prevents start and sets the message',
      () async {
    final t = _FakeSender();
    final fg = _FakeForeground();
    final c = _make(t: t, fg: fg, perms: () async =>
        const PermissionResult(camera: false, microphone: true));
    await c.startStreaming();
    expect(c.streaming, isFalse);
    expect(c.lastError, 'Camera permission is required');
    expect(t.startCalls, 0);
    expect(fg.starts, 0);
    expect(c.busy, isFalse);
  });

  test('snap before start uses a validating transport and succeeds',
      () async {
    final t = _FakeSender();
    _make(t: t, caps: _FixedCaps(only4k()));
    await Future<void>.delayed(Duration.zero);
    expect(t.settings.width, 3840); // a non-supported snap would have thrown
    expect(t.started, isFalse);
  });

  test('update before first start applies supported, rejects unsupported',
      () async {
    final t = _FakeSender();
    final c = _make(t: t);
    await Future<void>.delayed(Duration.zero);
    expect(await c.update(t.settings.copyWith(fps: 60)), isTrue);
    expect(t.settings.fps, 60);
    expect(
        await c.update(t.settings.copyWith(width: 7680, height: 4320)), isFalse);
    expect(t.settings.width, 1920);
  });

  test('update returns false and sets lastError when apply throws', () async {
    final t = _FakeSender();
    final c = _make(t: t);
    await Future<void>.delayed(Duration.zero);
    t.failApply = true;
    expect(await c.update(t.settings.copyWith(audioEnabled: false)), isFalse);
    expect(c.lastError, contains('Could not apply settings'));
  });

  test('failed snap does not start the stream with unsupported settings',
      () async {
    final t = _FakeSender()..failApply = true;
    final c = _make(t: t, caps: _FixedCaps(only4k()));
    await Future<void>.delayed(Duration.zero);
    await c.startStreaming();
    expect(c.streaming, isFalse);
    expect(t.startCalls, 0);
    expect(c.lastError, startsWith('Could not apply a supported camera mode'));
    expect(c.busy, isFalse);
  });

  test('microphone denied: streams with audio off, notice, service without mic',
      () async {
    final t = _FakeSender();
    final fg = _FakeForeground();
    final c = _make(
        t: t,
        fg: fg,
        perms: () async =>
            const PermissionResult(camera: true, microphone: false));
    expect(t.settings.audioEnabled, isTrue);
    await c.startStreaming();
    expect(c.streaming, isTrue);
    expect(t.settings.audioEnabled, isFalse);
    expect(c.notice, contains('Microphone permission denied'));
    expect(c.lastError, isNull);
    expect(c.microphoneAllowed, isFalse);
    expect(fg.micFlags, [false]);
    // The user cannot switch audio back on while the permission is missing.
    await c.update(t.settings.copyWith(audioEnabled: true));
    expect(t.settings.audioEnabled, isFalse);
  });

  test('both permissions granted: unchanged, no notice, mic service type',
      () async {
    final t = _FakeSender();
    final fg = _FakeForeground();
    final c = _make(
        t: t,
        fg: fg,
        perms: () async =>
            const PermissionResult(camera: true, microphone: true));
    await c.startStreaming();
    expect(c.streaming, isTrue);
    expect(t.settings.audioEnabled, isTrue);
    expect(c.notice, isNull);
    expect(c.microphoneAllowed, isTrue);
    expect(fg.micFlags, [true]);
  });

  test('camera denied is blocking even if the microphone is granted',
      () async {
    final c = _make(
        perms: () async =>
            const PermissionResult(camera: false, microphone: false));
    await c.startStreaming();
    expect(c.streaming, isFalse);
    expect(c.lastError, 'Camera permission is required');
    expect(c.notice, isNull);
  });

  test('foreground service types: camera always, microphone only if granted',
      () {
    expect(foregroundServiceTypes(microphone: true).length, 2);
    expect(foregroundServiceTypes(microphone: false).length, 1);
  });

  test('camera_unavailable session error becomes lastError', () async {
    final t = _FakeSender();
    final c = _make(t: t);
    t.emitSessionError('camera_unavailable');
    await Future<void>.delayed(Duration.zero);
    expect(c.lastError, 'Camera unavailable — is another app using it?');
  });

  test('revoking a trusted PC ends its live session', () async {
    final store = TrustedStore(MemoryKeyValueStore());
    final g = await store.add('PC 1');
    final t = _FakeSender();
    final c = PhoneController(
      transport: t,
      pin: PinService(),
      trusted: store,
      capabilities: _FakeCaps(),
      advertiser: _FakeAdvertiser(),
      deviceId: 'd',
      deviceName: 'n',
    );
    await c.revoke(g.id);
    expect(t.endedSessions, [g.id]);
    expect(c.trustedPcs, isEmpty);
  });
}
