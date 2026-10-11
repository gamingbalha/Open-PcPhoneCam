import 'package:flutter_test/flutter_test.dart';
import 'package:pc_app/discovery_service.dart';

void main() {
  test('parses host:port', () {
    final e = parseManualAddress('192.168.1.20:4242')!;
    expect(e.host, '192.168.1.20');
    expect(e.port, 4242);
  });

  test('rejects missing or invalid port and empty input', () {
    expect(parseManualAddress('192.168.1.20'), isNull);
    expect(parseManualAddress('192.168.1.20:abc'), isNull);
    expect(parseManualAddress('192.168.1.20:70000'), isNull);
    expect(parseManualAddress(''), isNull);
  });

  group('parseDeviceIdFromTxt', () {
    test('single id line', () {
      expect(parseDeviceIdFromTxt('id=abc'), 'abc');
    });
    test('multiple lines', () {
      expect(parseDeviceIdFromTxt('foo=bar\nid=xyz\nbaz=1'), 'xyz');
      expect(parseDeviceIdFromTxt('foo=bar\r\nid=xyz\r\n'), 'xyz');
    });
    test('missing id', () {
      expect(parseDeviceIdFromTxt('foo=bar\nidx=1'), isNull);
    });
    test('empty or blank id', () {
      expect(parseDeviceIdFromTxt(''), isNull);
      expect(parseDeviceIdFromTxt('id='), isNull);
    });
    test('value containing equals sign is preserved', () {
      expect(parseDeviceIdFromTxt('id=a=b'), 'a=b');
    });
  });
}
