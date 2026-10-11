import 'package:flutter/services.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

/// Thrown when the platform camera capabilities could not be queried.
class CameraCapabilitiesException implements Exception {
  CameraCapabilitiesException(this.message);

  final String message;

  @override
  String toString() => 'CameraCapabilitiesException: $message';
}

abstract interface class CameraCapabilitiesSource {
  Future<CameraCapabilities> load();
}

class PlatformCameraCapabilitiesSource implements CameraCapabilitiesSource {
  static const _channel = MethodChannel('dev.pcphonecam/camera');

  @override
  Future<CameraCapabilities> load() async {
    try {
      final raw = await _channel
          .invokeMethod<Map<Object?, Object?>>('getCapabilities');
      return CameraCapabilities.fromPlatform(raw ?? const {});
    } on PlatformException catch (e) {
      throw CameraCapabilitiesException(
          'Camera query failed (${e.code}): ${e.message ?? 'unknown error'}');
    } on MissingPluginException {
      throw CameraCapabilitiesException(
          'Camera capability query is not available on this platform');
    }
  }
}

/// In-memory source for tests and previews.
class FakeCameraCapabilitiesSource implements CameraCapabilitiesSource {
  FakeCameraCapabilitiesSource(this.capabilities);

  final CameraCapabilities capabilities;

  @override
  Future<CameraCapabilities> load() async => capabilities;
}
