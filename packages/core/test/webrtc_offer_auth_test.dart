import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  reconnectPolicyTests();
  final key = Uint8List.fromList(List.filled(32, 7));

  test('offer MAC does not validate as answer MAC (no reflection)', () {
    expect(macEquals(offerMac(key, 'sdp'), answerMac(key, 'sdp')), isFalse);
  });

  test('tampered SDP fails verification (review focus 3)', () {
    final mac = offerMac(key, 'v=0 original');
    expect(macEquals(mac, offerMac(key, 'v=0 tampered')), isFalse);
  });

  test('wrong key fails verification (review focus 3)', () {
    final other = Uint8List.fromList(List.filled(32, 9));
    expect(macEquals(offerMac(key, 'sdp'), offerMac(other, 'sdp')), isFalse);
  });

  final caps = CameraCapabilities({
    CameraFacing.back: [
      const CameraMode(3840, 2160, 60),
      const CameraMode(1920, 1080, 120),
    ],
  });

  test('validateRequest accepts a supported mode', () {
    final r = StreamSettings.defaults
        .copyWith(width: 3840, height: 2160, fps: 30);
    expect(validateRequest(caps, r), isNull);
  });

  test('validateRequest rejects unsupported mode with reason '
      '(review focus 2)', () {
    final r = StreamSettings.defaults
        .copyWith(width: 7680, height: 4320, fps: 120);
    expect(validateRequest(caps, r), 'unsupported_mode');
  });

  test('validateRequest rejects fps above the mode maximum', () {
    final r = StreamSettings.defaults
        .copyWith(width: 3840, height: 2160, fps: 120);
    expect(validateRequest(caps, r), 'unsupported_mode');
  });

  test('validateRequest rejects a camera that does not exist', () {
    final r = StreamSettings.defaults.copyWith(camera: CameraFacing.front);
    expect(validateRequest(caps, r), 'unsupported_mode');
  });
}

void reconnectPolicyTests() {
  group('reconnect policy', () {
    test('only busy and locked_out are retryable', () {
      expect(isRetryableWhileReconnecting('busy'), isTrue);
      expect(isRetryableWhileReconnecting('locked_out'), isTrue);
      expect(isRetryableWhileReconnecting('bad_credentials'), isFalse);
      expect(isRetryableWhileReconnecting('protocol'), isFalse);
    });

    test('delay honours retryAfter for locked_out, capped at 60 s', () {
      const step = Duration(seconds: 2);
      expect(reconnectDelay('busy', 30, step), step);
      expect(reconnectDelay('locked_out', null, step), step);
      expect(reconnectDelay('locked_out', 20, step), const Duration(seconds: 20));
      expect(reconnectDelay('locked_out', 1, step), step);
      expect(reconnectDelay('locked_out', 900, step), maxReconnectDelay);
    });

    test('RememberGate allows one grant per session', () {
      final g = RememberGate();
      expect(g.tryConsume(), isTrue);
      expect(g.tryConsume(), isFalse);
      g.reset();
      expect(g.tryConsume(), isTrue);
    });
  });
}
