import 'dart:async';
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

/// The phone could not open its camera (busy, missing, or it hung).
class CameraUnavailableException implements Exception {
  CameraUnavailableException([this.detail]);
  final String? detail;
  @override
  String toString() =>
      'CameraUnavailableException${detail == null ? '' : ': $detail'}';
}

/// Auth/session failure reason sent by the phone when media capture failed.
const String cameraUnavailableReason = 'camera_unavailable';

/// Upper bound for a single getUserMedia call.
const Duration getUserMediaTimeout = Duration(seconds: 10);

/// Phone side: from successful handshake until the session is `connected`
/// (signaling finished and, afterwards, the media connection up).
const Duration sessionSetupTimeout = Duration(seconds: 30);

/// PC side: from signaling done until the media connection is `connected`.
const Duration receiverConnectTimeout = Duration(seconds: 30);

/// Awaits [f] for at most [limit]; on timeout throws [onTimeout]'s result.
Future<T> withDeadline<T>(
        Future<T> f, Duration limit, Object Function() onTimeout) =>
    f.timeout(limit, onTimeout: () => throw onTimeout());

/// The reason code to tell the peer for a session setup [error], or null when
/// the peer should simply see the connection close.
String? sessionFailureReason(Object error) =>
    error is CameraUnavailableException ? cameraUnavailableReason : null;

/// True when a pending connection attempt must be given up: it has not become
/// `connected` within [limit] since [startedAt].
bool setupDeadlineExpired({
  required DateTime startedAt,
  required DateTime now,
  required bool connected,
  Duration limit = sessionSetupTimeout,
}) =>
    !connected && now.difference(startedAt) >= limit;
