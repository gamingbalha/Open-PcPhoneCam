import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

import 'discovery_service.dart';
import 'remembered_phones.dart';

class PcController extends ChangeNotifier {
  PcController({
    required this.transport,
    required DiscoveryService discovery,
    required RememberedPhones remembered,
  })  : _discovery = discovery,
        _remembered = remembered {
    _subs.add(_discovery.phones.listen((p) {
      phones = p;
      _notify();
    }));
    _subs.add(transport.state.listen((s) {
      connection = s;
      if (s == TransportState.failed) {
        unawaited(_handleFailure().then((_) => _notify()));
      }
      _notify();
    }));
    _subs.add(transport.settingsChanges.listen((_) => _notify()));
    _subs.add(transport.rejections.listen((r) {
      error = _describeRejection(r);
      _notify();
    }));
    _subs.add(transport.trustedGrants.listen(_onGrant));
    unawaited(_discovery.start());
  }

  final ReceiverTransport transport;
  final DiscoveryService _discovery;
  final RememberedPhones _remembered;
  final _subs = <StreamSubscription<Object?>>[];

  List<PhoneEndpoint> phones = const [];
  TransportState connection = TransportState.idle;
  String? error;

  /// Set when a "remember this PC" token could not be saved on this computer.
  String? saveWarning;

  PhoneEndpoint? _current;
  bool _usedRemembered = false;
  bool _failureHandled = false;
  bool _disposed = false;

  bool isRemembered(PhoneEndpoint e) => _remembered.lookup(e.deviceId) != null;

  Future<void> connectWithPin(PhoneEndpoint e, String pin,
      {bool remember = false}) async {
    _begin(e, usedRemembered: false);
    await _connect(
        e,
        () => transport.connect(e,
            credentialId: pinCredentialId, secret: pin, remember: remember));
  }

  Future<void> connectRemembered(PhoneEndpoint e) async {
    final t = _remembered.lookup(e.deviceId);
    if (t == null) {
      error = 'No saved token for this phone. Enter its PIN.';
      saveWarning = null;
      _notify();
      return;
    }
    _begin(e, usedRemembered: true);
    await _connect(
        e, () => transport.connect(e, credentialId: t.id, secret: t.secret));
  }

  void _begin(PhoneEndpoint e, {required bool usedRemembered}) {
    _current = e;
    _usedRemembered = usedRemembered;
    _failureHandled = false;
    error = null;
    saveWarning = null;
    _notify();
  }

  Future<void> _connect(PhoneEndpoint e, Future<void> Function() go) async {
    try {
      await go();
    } catch (_) {
      error = _messageFor(null);
      connection = TransportState.failed;
      _failureHandled = true;
      _notify();
      return;
    }
    // Deterministic: do not rely on the state stream having been delivered.
    if (transport.currentState == TransportState.failed) {
      connection = TransportState.failed;
      await _handleFailure();
    } else {
      connection = transport.currentState;
    }
    _notify();
  }

  /// Sends a settings request to the phone; failures are surfaced through
  /// [error] instead of propagating.
  Future<void> requestSettings(StreamSettings s) async {
    try {
      await transport.requestSettings(s);
    } catch (_) {
      error = 'Could not send the setting to the phone.';
      _notify();
    }
  }

  Future<void> disconnect() async {
    error = null;
    saveWarning = null;
    try {
      await transport.disconnect();
    } finally {
      connection = transport.currentState;
      _notify();
    }
  }

  Future<void> _onGrant(({String id, String secret}) g) async {
    final p = _current;
    if (p == null) return;
    await _remembered.save(p.deviceId, g.id, g.secret);
    saveWarning = _remembered.lastSaveFailed
        ? "Could not save the 'remember this PC' token on this computer"
        : null;
    _notify();
  }

  Future<void> _handleFailure() async {
    if (_failureHandled) return;
    _failureHandled = true;
    final reason = transport.lastAuthFailure;
    error = _messageFor(reason);
    final p = _current;
    if (reason == 'bad_credentials' && _usedRemembered && p != null) {
      // Trust was revoked on the phone: forget it and ask for the PIN.
      error = 'This phone no longer trusts this PC. Enter its PIN.';
      await _remembered.forget(p.deviceId);
    }
  }

  String _messageFor(String? reason) => switch (reason) {
        'locked_out' => 'Too many wrong PINs. Wait a minute and use the new '
            'PIN shown on the phone.',
        'busy' => 'The phone is already streaming to another PC.',
        'bad_credentials' => 'Wrong PIN.',
        'unreachable' => 'Phone not reachable. Check that both devices are on '
            'the same network and the app is streaming.',
        'protocol' => 'The phone sent an invalid response.',
        'camera_unavailable' => 'The phone could not open its camera. Close '
            'other apps that use the camera and try again.',
        _ => 'Could not connect.',
      };

  String _describeRejection(String reason) => switch (reason) {
        'unsupported_mode' => 'The phone camera does not support that mode.',
        _ => 'The phone could not apply that setting.',
      };

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    unawaited(_discovery.stop());
    super.dispose();
  }
}
