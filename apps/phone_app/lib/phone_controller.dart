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
      notifyListeners();
    }));
    _subs.add(transport.settingsChanges.listen((_) => notifyListeners()));
    _subs.add(_pin.changes.listen((_) => notifyListeners()));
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

  String get pin => _pin.pin;
  StreamSettings get settings => transport.settings;
  List<TrustedEntry> get trustedPcs => _trusted.entries;

  Future<void> startStreaming() async {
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
    notifyListeners();
  }

  Future<void> _rollback() async {
    for (final undo in <Future<void> Function()>[
      _advertiser.unregister,
      transport.stop,
      () async => _foreground?.stop(),
    ]) {
      try {
        await undo();
      } catch (_) {
        // best-effort cleanup; the original error is rethrown
      }
    }
    streaming = false;
  }

  Future<void> stopStreaming() async {
    await _advertiser.unregister();
    await transport.stop();
    await _foreground?.stop();
    streaming = false;
    notifyListeners();
  }

  Future<void> update(StreamSettings s) async {
    if (!caps.supports(s.camera, s.width, s.height, s.fps)) return;
    await transport.applySettings(s);
    notifyListeners();
  }

  Future<void> revoke(String id) async {
    await _trusted.remove(id);
    notifyListeners();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }
}
