import 'dart:async';

import 'package:flutter/widgets.dart';

import '../discovery.dart';
import '../models.dart';
import '../transport.dart';

/// In-memory [ReceiverTransport] for tests.
class FakeReceiverTransport implements ReceiverTransport {
  final connectCalls =
      <({String credentialId, String secret, bool remember})>[];
  final _state = StreamController<TransportState>.broadcast();
  final _settings = StreamController<void>.broadcast();
  final _rejections = StreamController<String>.broadcast();
  final _grants = StreamController<({String id, String secret})>.broadcast();
  String? _failure;
  String? _lastFailure;
  TransportState _current = TransportState.idle;
  StreamSettings? _effective;
  CameraCapabilities? _capabilities;

  /// The next `connect` ends in a failed state with this reason.
  void failWith(String reason) => _failure = reason;

  void emitGrant({required String id, required String secret}) =>
      _grants.add((id: id, secret: secret));

  void emitRejection(String reason) => _rejections.add(reason);

  void emitState(TransportState s, {String? authFailure}) {
    _current = s;
    if (authFailure != null) _lastFailure = authFailure;
    _state.add(s);
  }

  /// Sets what the phone reports and notifies `settingsChanges` listeners.
  void emitSettings(StreamSettings? effective, [CameraCapabilities? caps]) {
    _effective = effective;
    if (caps != null) _capabilities = caps;
    _settings.add(null);
  }

  @override
  Future<void> connect(PhoneEndpoint endpoint,
      {required String credentialId,
      required String secret,
      bool remember = false}) async {
    connectCalls
        .add((credentialId: credentialId, secret: secret, remember: remember));
    if (_failure != null) {
      _lastFailure = _failure;
      _failure = null;
      _current = TransportState.failed;
    } else {
      _lastFailure = null;
      _current = TransportState.connected;
    }
    _state.add(_current);
  }

  @override
  Future<void> disconnect() async {
    _current = TransportState.closed;
    _state.add(_current);
  }

  @override
  Future<void> requestSettings(StreamSettings s) async {}
  @override
  StreamSettings? get effectiveSettings => _effective;
  @override
  CameraCapabilities? get capabilities => _capabilities;
  @override
  Stream<void> get settingsChanges => _settings.stream;
  @override
  Stream<String> get rejections => _rejections.stream;
  @override
  Stream<({String id, String secret})> get trustedGrants => _grants.stream;
  @override
  String? get lastAuthFailure => _lastFailure;
  @override
  Widget buildVideoView({required int quarterTurns}) => const SizedBox();
  @override
  Stream<TransportState> get state => _state.stream;
  @override
  TransportState get currentState => _current;
  @override
  Future<void> dispose() async {}
}
