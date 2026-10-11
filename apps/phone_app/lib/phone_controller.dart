import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

import 'advertiser.dart';
import 'camera_capabilities_source.dart';
import 'foreground.dart';

/// Outcome of the runtime permission request.
class PermissionResult {
  const PermissionResult({required this.camera, required this.microphone});
  final bool camera;
  final bool microphone;
}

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
    this.ensurePermissions,
    Future<List<String>> Function()? addressLookup,
  })  : _addressLookup = addressLookup ?? _defaultAddresses,
        _pin = pin,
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
    _subs.add(transport.sessionErrors.listen((reason) {
      if (reason == cameraUnavailableReason) {
        lastError = 'Camera unavailable — is another app using it?';
        _notify();
      }
    }));
    // Load capabilities up front so the settings panel is available before
    // streaming. A failing query must not crash startup; startStreaming
    // retries and surfaces the error.
    unawaited(_capsSource.load().then((c) async {
      caps = c;
      try {
        await _snapSettings();
      } catch (_) {
        // startStreaming retries the snap and reports the failure.
      }
      _notify();
    }).catchError((Object _) {}));
  }

  final SenderTransport transport;
  final String deviceId;
  final String deviceName;

  /// Requests runtime permissions. A denied camera blocks streaming; a denied
  /// microphone only disables audio. Null skips the check (tests).
  final Future<PermissionResult> Function()? ensurePermissions;
  final Future<List<String>> Function() _addressLookup;
  final PinService _pin;
  final TrustedStore _trusted;
  final CameraCapabilitiesSource _capsSource;
  final Advertiser _advertiser;
  final ForegroundController? _foreground;
  final _subs = <StreamSubscription<Object?>>[];

  bool streaming = false;

  /// Port the transport listens on; null when not streaming.
  int? port;

  /// Non-loopback IPv4 addresses of this phone; empty when not streaming.
  List<String> addresses = const [];
  TransportState connection = TransportState.idle;
  CameraCapabilities caps = CameraCapabilities({});

  /// Message for the last failed start/stop; cleared on a new attempt.
  String? lastError;

  /// Non-blocking information (e.g. streaming without audio).
  String? notice;

  /// False when the microphone permission was denied: audio is forced off.
  bool microphoneAllowed = true;

  bool _busy = false;
  bool _disposed = false;

  /// True while a start or stop is in flight.
  bool get busy => _busy;

  String get pin => _pin.pin;
  StreamSettings get settings => transport.settings;
  List<TrustedEntry> get trustedPcs => _trusted.entries;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// If the current settings are not supported by [caps], moves them to the
  /// closest supported mode. Does nothing when caps are empty. Throws if the
  /// transport refuses the snapped settings.
  Future<void> _snapSettings() async {
    final s = transport.settings;
    if (caps.supports(s.camera, s.width, s.height, s.fps)) return;
    var camera = s.camera;
    if (caps.modesFor(camera).isEmpty) {
      final other = [
        for (final f in CameraFacing.values)
          if (caps.modesFor(f).isNotEmpty) f,
      ];
      if (other.isEmpty) return;
      camera = other.first;
    }
    final target = s.width * s.height;
    final modes = caps.modesFor(camera);
    var best = modes.first;
    for (final m in modes) {
      if ((m.width * m.height - target).abs() <
          (best.width * best.height - target).abs()) {
        best = m;
      }
    }
    final fps = s.fps < best.maxFps ? s.fps : best.maxFps;
    await transport.applySettings(s.copyWith(
        camera: camera,
        width: best.width,
        height: best.height,
        fps: fps < 1 ? 1 : fps));
  }

  /// Start or stop depending on the current state; errors land in
  /// [lastError] instead of propagating.
  Future<void> toggle() async {
    try {
      if (streaming) {
        await stopStreaming();
      } else {
        await startStreaming();
      }
    } catch (_) {
      // reported through lastError
    }
  }

  /// No-op while another start/stop is in flight or already streaming.
  Future<void> startStreaming() async {
    if (_busy || streaming) return;
    _busy = true;
    lastError = null;
    notice = null;
    _notify();
    try {
      final check = ensurePermissions;
      final perms = check == null
          ? const PermissionResult(camera: true, microphone: true)
          : await check();
      if (!perms.camera) {
        lastError = 'Camera permission is required';
        return;
      }
      microphoneAllowed = perms.microphone;
      caps = await _capsSource.load();
      try {
        await _snapSettings();
      } catch (e) {
        lastError = 'Could not apply a supported camera mode: $e';
        return;
      }
      if (!perms.microphone) {
        notice = 'Microphone permission denied — streaming without audio';
        final s = transport.settings;
        if (s.audioEnabled) {
          try {
            await transport.applySettings(s.copyWith(audioEnabled: false));
          } catch (e) {
            lastError = 'Could not turn audio off: $e';
            return;
          }
        }
      }
      try {
        await _foreground?.start(microphone: perms.microphone);
        final p = await transport.start();
        port = p;
        await _advertiser.register(
            name: deviceName, deviceId: deviceId, port: p);
      } catch (_) {
        await _rollback();
        rethrow;
      }
      streaming = true;
      addresses = await _loadAddresses();
    } catch (e) {
      lastError ??= 'Could not start streaming: $e';
      rethrow;
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<List<String>> _loadAddresses() async {
    try {
      return await _addressLookup();
    } catch (_) {
      return const [];
    }
  }

  static Future<List<String>> _defaultAddresses() async {
    final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4, includeLoopback: false);
    return [
      for (final i in ifaces)
        for (final a in i.addresses)
          if (!a.isLoopback) a.address,
    ];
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
    port = null;
    addresses = const [];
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
    lastError = null;
    _notify();
    try {
      final error = await _teardown();
      if (error != null) {
        lastError = 'Could not stop cleanly: $error';
        throw error;
      }
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Returns true when applied, false when the settings were rejected.
  Future<bool> update(StreamSettings s) async {
    if (!caps.supports(s.camera, s.width, s.height, s.fps)) return false;
    if (!microphoneAllowed && s.audioEnabled) {
      s = s.copyWith(audioEnabled: false);
    }
    try {
      await transport.applySettings(s);
    } catch (e) {
      lastError = 'Could not apply settings: $e';
      _notify();
      return false;
    }
    _notify();
    return true;
  }

  Future<void> revoke(String id) async {
    await _trusted.remove(id);
    try {
      // A revoked PC must not keep streaming.
      await transport.endSessionFor(id);
    } catch (_) {}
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
