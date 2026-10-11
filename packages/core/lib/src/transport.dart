import 'package:flutter/widgets.dart';

import 'discovery.dart';
import 'models.dart';

enum TransportState {
  idle,
  connecting,
  authenticating,
  connected,
  reconnecting,
  failed,
  closed,
}

abstract interface class Transport {
  Stream<TransportState> get state;
  TransportState get currentState;
  Future<void> dispose();
}

abstract interface class SenderTransport implements Transport {
  /// Starts accepting connections. Returns the signaling port.
  Future<int> start();
  Future<void> stop();

  StreamSettings get settings;
  Stream<StreamSettings> get settingsChanges;

  /// Phone-side change of settings (phone is the authority).
  Future<void> applySettings(StreamSettings s);

  /// Ends the live session if it was authenticated with [credentialId]
  /// (e.g. a trusted PC that was just revoked). Idempotent.
  Future<void> endSessionFor(String credentialId);

  /// Reason code of the last session setup failure (`camera_unavailable`),
  /// null if none since the last session started.
  String? get lastSessionError;

  /// Emits a reason code whenever a session setup fails after authentication.
  Stream<String> get sessionErrors;
}

abstract interface class ReceiverTransport implements Transport {
  Future<void> connect(
    PhoneEndpoint endpoint, {
    required String credentialId,
    required String secret,
    bool remember = false,
  });
  Future<void> disconnect();

  Future<void> requestSettings(StreamSettings s);
  StreamSettings? get effectiveSettings;
  CameraCapabilities? get capabilities;
  Stream<void> get settingsChanges;
  Stream<String> get rejections;

  /// Emitted when the phone grants a "remember this PC" credential.
  Stream<({String id, String secret})> get trustedGrants;

  /// Reason of the last authentication failure (`bad_credentials`,
  /// `locked_out`, `busy`, ...), null if none.
  String? get lastAuthFailure;

  Widget buildVideoView({required int quarterTurns});
}
