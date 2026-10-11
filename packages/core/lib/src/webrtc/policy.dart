import 'dart:typed_data';

import '../crypto/srp.dart';
import '../models.dart';

String offerMac(Uint8List key, String sdp) => messageMac(key, 'offer', sdp);
String answerMac(Uint8List key, String sdp) => messageMac(key, 'answer', sdp);

/// Returns null if [requested] is supported, otherwise a rejection reason.
String? validateRequest(CameraCapabilities caps, StreamSettings requested) {
  if (!caps.supports(requested.camera, requested.width, requested.height,
      requested.fps)) {
    return 'unsupported_mode';
  }
  return null;
}

/// Returns [current] when it already lists modes, otherwise loads them.
Future<CameraCapabilities> ensureCapabilities(CameraCapabilities current,
        Future<CameraCapabilities> Function() load) async =>
    current.modes.isNotEmpty ? current : await load();

/// Longest wait between reconnect attempts.
const Duration maxReconnectDelay = Duration(seconds: 60);

/// While reconnecting after an established stream, only these rejection
/// reasons are transient. `bad_credentials` and `protocol` are terminal.
bool isRetryableWhileReconnecting(String reason) =>
    reason == 'busy' || reason == 'locked_out';

/// Delay before the next reconnect attempt. A `locked_out` rejection waits at
/// least [retryAfterSeconds] when given; the result never exceeds
/// [maxReconnectDelay].
Duration reconnectDelay(
    String reason, int? retryAfterSeconds, Duration backoffStep) {
  var d = backoffStep;
  if (reason == 'locked_out' && retryAfterSeconds != null) {
    final wait = Duration(seconds: retryAfterSeconds < 0 ? 0 : retryAfterSeconds);
    if (wait > d) d = wait;
  }
  return d > maxReconnectDelay ? maxReconnectDelay : d;
}

/// Allows at most one "remember this PC" grant per session.
class RememberGate {
  bool _used = false;

  /// True the first time it is called after construction or [reset].
  bool tryConsume() {
    if (_used) return false;
    _used = true;
    return true;
  }

  void reset() => _used = false;
}
