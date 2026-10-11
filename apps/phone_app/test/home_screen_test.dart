import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:phone_app/home_screen.dart';

void main() {
  test('connection status is human readable', () {
    expect(connectionStatusText(TransportState.idle), 'Waiting for a PC');
    expect(connectionStatusText(TransportState.authenticating),
        'Checking PIN…');
    expect(connectionStatusText(TransportState.connecting), 'Connecting…');
    expect(connectionStatusText(TransportState.connected), 'Streaming to PC');
    for (final s in TransportState.values) {
      expect(connectionStatusText(s), isNot(s.name));
    }
  });

  test('formatAddress joins ip and port', () {
    expect(formatAddress('192.168.1.20', 5000), '192.168.1.20:5000');
  });
}
