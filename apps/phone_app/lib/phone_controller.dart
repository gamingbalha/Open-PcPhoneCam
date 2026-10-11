import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

import 'advertiser.dart';
import 'camera_capabilities_source.dart';
import 'foreground.dart';

class PhoneController extends ChangeNotifier {
  PhoneController({
    required this.transport,
    required PinService pin,
    required TrustedStore trusted,
    required CameraCapabilitiesSource capabilities,
    required Advertiser advertiser,
    required this.deviceId,
    required this.deviceName,
    ForegroundController? foreground,
  })  : _pin = pin,
        _trusted = trusted,
        _capsSource = capabilities,
        _advertiser = advertiser,
        _foreground = foreground {
    _subs.add(transport.state.listen((s) {
      connection = s;
      // The UI reads `trustedPcs` in build, so this also refreshes the list
      // of trusted PCs when a new PC pairs.
      _notify();
    }));
    _subs.add(transport.settingsChanges.listen((_) => _notify()));
    _subs.add(_pin.changes.listen((_) => _notify()));
    // Load capabilities up front so the settings panel is available before
    // streaming. A failing query must not crash startup; startStreaming
    // retries and surfaces the error.
    unawaited(_capsSource.load().then((c) {
      caps = c;
      _notify();
    }).catchError((Object _) {}));
  }

  final SenderTransport transport;
  final String deviceId;
  final String deviceName;
  final PinService _pin;
  final TrustedStore _trusted;
  final CameraCapabilitiesSource _capsSource;
  final Advertiser _advertiser;
  final ForegroundController? _foreground;
  final _subs = <StreamSubscription<Object?>>[];

  bool streaming = false;
  TransportState connection = TransportState.idle;
  CameraCapabilities caps = CameraCapabilities({});

  bool _busy = false;
  bool _disposed = false;

  String get pin => _pin.pin;
  StreamSettings get settings => transport.settings;
  List<TrustedEntry> get trustedPcs => _trusted.entries;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// No-op while another start/stop is in flight or already streaming.
  Future<void> startStreaming() async {
    if (_busy || streaming) return;
    _busy = true;
    try {
      caps = await _capsSource.load();
      try {
        await _foreground?.start();
        final port = await transport.start();
        await _advertiser.register(
            name: deviceName, deviceId: deviceId, port: port);
      } catch (_) {
        await _rollback();
        rethrow;
      }
      streaming = true;
      _notify();
    } finally {
      _busy = false;
    }
  }

  /// Best-effort teardown; returns the first error (if any).
  Future<Object?> _teardown() async {
    Object? first;
    for (final undo in <Future<void> Function()>[
      _advertiser.unregister,
      transport.stop,
      () async => _foreground?.stop(),
    ]) {
      try {
        await undo();
      } catch (e) {
        first ??= e;
      }
    }
    streaming = false;
    return first;
  }

  Future<void> _rollback() async {
    // The original error is rethrown by the caller; cleanup errors are dropped.
    await _teardown();
  }

  /// No-op while another start/stop is in flight or not streaming.
  Future<void> stopStreaming() async {
    if (_busy || !streaming) return;
    _busy = true;
    try {
      final error = await _teardown();
      _notify();
      if (error != null) throw error;
    } finally {
      _busy = false;
    }
  }

  Future<void> update(StreamSettings s) async {
    if (!caps.supports(s.camera, s.width, s.height, s.fps)) return;
    await transport.applySettings(s);
    _notify();
  }

  Future<void> revoke(String id) async {
    await _trusted.remove(id);
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }
}
