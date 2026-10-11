import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  final caps = CameraCapabilities({
    CameraFacing.back: [const CameraMode(1920, 1080, 60)],
  });

  final samples = <Message>[
    const AuthA('pin', 'ab12'),
    const AuthB('cd34', 'ef56'),
    const AuthM1('aa'),
    const AuthM2('bb'),
    const AuthFail('locked_out', retryAfterSeconds: 42),
    const AuthFail('bad_credentials'),
    const Offer('v=0...', 'mac1'),
    const Answer('v=0...', 'mac2'),
    SettingsRequest(StreamSettings.defaults),
    SettingsState(StreamSettings.defaults, caps),
    const SettingsRejected('unsupported_mode'),
    const RememberRequest(),
    const TrustedGrant('id1', 'secret1'),
    const Bye(),
  ];

  for (final m in samples) {
    test('round trip ${m.runtimeType}', () {
      final decoded = decodeMessage(encodeMessage(m));
      expect(decoded.runtimeType, m.runtimeType);
      expect(encodeMessage(decoded), encodeMessage(m));
    });
  }

  test('unknown type throws FormatException', () {
    expect(() => decodeMessage('{"t":"nope"}'), throwsFormatException);
  });

  test('non-object JSON throws FormatException', () {
    expect(() => decodeMessage('[1,2]'), throwsFormatException);
    expect(() => decodeMessage('not json'), throwsFormatException);
  });

  test('missing fields throw FormatException', () {
    expect(() => decodeMessage('{"t":"auth_a"}'), throwsFormatException);
  });

  test('oversized payload throws FormatException', () {
    final big = '{"t":"offer","sdp":"${'x' * (maxMessageBytes + 1)}","mac":""}';
    expect(() => decodeMessage(big), throwsFormatException);
  });

  test('wrong-typed fields throw FormatException', () {
    for (final raw in [
      '{"t":"settings_request","settings":5}',
      '{"t":"settings_state","effective":[],"capabilities":{}}',
      '{"t":"auth_fail","reason":"x","retryAfterSeconds":"5"}',
      '{"t":null}',
      '{"t":5}',
    ]) {
      expect(() => decodeMessage(raw), throwsFormatException, reason: raw);
    }
  });
}
