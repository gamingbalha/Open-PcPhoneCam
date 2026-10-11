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

  test('trims host, supports bracketed IPv6, strict port digits', () {
    expect(parseManualAddress('  192.168.1.20 :4242 ')!.host, '192.168.1.20');
    final v6 = parseManualAddress('[::1]:4242')!;
    expect(v6.host, '::1');
    expect(v6.port, 4242);
    expect(parseManualAddress('192.168.1.20:0x50'), isNull);
    expect(parseManualAddress('192.168.1.20:+80'), isNull);
    expect(parseManualAddress('192.168.1.20: 80'), isNull);
    expect(parseManualAddress('192.168.1.20:0'), isNull);
    expect(parseManualAddress('[::1]'), isNull);
    expect(parseManualAddress('::1:4242'), isNull);
  });

  test('instanceNameFromPtr keeps dots in the instance name', () {
    expect(instanceNameFromPtr('Ben.s Phone._pcphonecam._tcp.local'),
        'Ben.s Phone');
    expect(instanceNameFromPtr('Pixel._pcphonecam._tcp.local'), 'Pixel');
    expect(instanceNameFromPtr('weird.name'), 'weird');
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
