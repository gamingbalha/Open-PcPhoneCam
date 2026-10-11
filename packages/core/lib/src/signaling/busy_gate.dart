import '../messages.dart';
import 'channel.dart';

/// Allows one session (including its pre-auth handshake) at a time; a second
/// client is refused with `AuthFail('busy')` and its channel is closed.
class BusyGate {
  bool _busy = false;
  bool get isBusy => _busy;

  Future<void> run(MessageChannel ch, Future<void> Function() session) async {
    if (_busy) {
      try {
        ch.send(const AuthFail('busy'));
      } catch (_) {}
      try {
        await ch.close();
      } catch (_) {}
      return;
    }
    _busy = true;
    try {
      await session();
    } catch (_) {
      // Session failures are handled by the caller's own teardown.
    } finally {
      _busy = false;
    }
  }
}
