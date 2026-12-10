import 'dart:convert';

import 'models.dart';

const int maxMessageBytes = 65536;

sealed class Message {
  const Message();
  String get type;
  Map<String, Object?> body() => const {};
}

class AuthA extends Message {
  const AuthA(this.credentialId, this.a);
  final String credentialId;
  final String a;
  @override
  String get type => 'auth_a';
  @override
  Map<String, Object?> body() => {'credentialId': credentialId, 'a': a};
}

class AuthB extends Message {
  const AuthB(this.salt, this.b);
  final String salt;
  final String b;
  @override
  String get type => 'auth_b';
  @override
  Map<String, Object?> body() => {'salt': salt, 'b': b};
}

class AuthM1 extends Message {
  const AuthM1(this.m1);
  final String m1;
  @override
  String get type => 'auth_m1';
  @override
  Map<String, Object?> body() => {'m1': m1};
}

class AuthM2 extends Message {
  const AuthM2(this.m2);
  final String m2;
  @override
  String get type => 'auth_m2';
  @override
  Map<String, Object?> body() => {'m2': m2};
}

class AuthFail extends Message {
  const AuthFail(this.reason, {this.retryAfterSeconds});
  final String reason;
  final int? retryAfterSeconds;
  @override
  String get type => 'auth_fail';
  @override
  Map<String, Object?> body() => {
        'reason': reason,
        if (retryAfterSeconds != null) 'retryAfterSeconds': retryAfterSeconds,
      };
}

class Offer extends Message {
  const Offer(this.sdp, this.mac);
  final String sdp;
  final String mac;
  @override
  String get type => 'offer';
  @override
  Map<String, Object?> body() => {'sdp': sdp, 'mac': mac};
}

class Answer extends Message {
  const Answer(this.sdp, this.mac);
  final String sdp;
  final String mac;
  @override
  String get type => 'answer';
  @override
  Map<String, Object?> body() => {'sdp': sdp, 'mac': mac};
}

class SettingsRequest extends Message {
  const SettingsRequest(this.settings);
  final StreamSettings settings;
  @override
  String get type => 'settings_request';
  @override
  Map<String, Object?> body() => {'settings': settings.toJson()};
}

class SettingsState extends Message {
  const SettingsState(this.effective, this.capabilities);
  final StreamSettings effective;
  final CameraCapabilities capabilities;
  @override
  String get type => 'settings_state';
  @override
  Map<String, Object?> body() => {
        'effective': effective.toJson(),
        'capabilities': capabilities.toJson(),
      };
}

class SettingsRejected extends Message {
  const SettingsRejected(this.reason);
  final String reason;
  @override
  String get type => 'settings_rejected';
  @override
  Map<String, Object?> body() => {'reason': reason};
}

class RememberRequest extends Message {
  /// [name] is the PC's own name, shown in the phone's trusted list.
  const RememberRequest([this.name = '']);
  final String name;
  @override
  String get type => 'remember_request';
  @override
  Map<String, Object?> body() => {'name': name};
}

class TrustedGrant extends Message {
  const TrustedGrant(this.id, this.secret);
  final String id;
  final String secret;
  @override
  String get type => 'trusted_grant';
  @override
  Map<String, Object?> body() => {'id': id, 'secret': secret};
}

class Bye extends Message {
  const Bye();
  @override
  String get type => 'bye';
}

String encodeMessage(Message m) => jsonEncode({'t': m.type, ...m.body()});

Message decodeMessage(String s) {
  if (s.length > maxMessageBytes) {
    throw const FormatException('message too large');
  }
  final Object? raw;
  try {
    raw = jsonDecode(s);
  } on FormatException {
    rethrow;
  }
  if (raw is! Map) throw const FormatException('message is not an object');
  final j = raw.cast<String, Object?>();
  try {
    return switch (j['t']) {
      'auth_a' => AuthA(j['credentialId']! as String, j['a']! as String),
      'auth_b' => AuthB(j['salt']! as String, j['b']! as String),
      'auth_m1' => AuthM1(j['m1']! as String),
      'auth_m2' => AuthM2(j['m2']! as String),
      'auth_fail' => AuthFail(
          j['reason']! as String,
          retryAfterSeconds: j['retryAfterSeconds'] as int?,
        ),
      'offer' => Offer(j['sdp']! as String, j['mac']! as String),
      'answer' => Answer(j['sdp']! as String, j['mac']! as String),
      'settings_request' => SettingsRequest(StreamSettings.fromJson(
          (j['settings']! as Map).cast<String, Object?>())),
      'settings_state' => SettingsState(
          StreamSettings.fromJson(
              (j['effective']! as Map).cast<String, Object?>()),
          CameraCapabilities.fromJson(
              (j['capabilities']! as Map).cast<String, Object?>()),
        ),
      'settings_rejected' => SettingsRejected(j['reason']! as String),
      'remember_request' => RememberRequest(j['name'] as String? ?? ''),
      'trusted_grant' =>
        TrustedGrant(j['id']! as String, j['secret']! as String),
      'bye' => const Bye(),
      _ => throw FormatException('unknown message type: ${j['t']}'),
    };
  } on FormatException {
    rethrow;
  } on TypeError {
    throw const FormatException('malformed message');
  } on ArgumentError {
    throw const FormatException('malformed message');
  }
}
