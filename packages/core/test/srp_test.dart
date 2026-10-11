import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  (SrpClientSession, SrpServerSession) exchange(String clientPin, String serverPin) {
    final verifier = createSrpVerifier(serverPin);
    final server = SrpServerSession(verifier);
    final client = SrpClientSession(clientPin);
    server.receiveA(client.A);
    client.receiveB(verifier.salt, server.B);
    return (client, server);
  }

  test('matching PIN: evidence verifies both ways, keys equal', () {
    final (client, server) = exchange('123456', '123456');
    expect(server.verifyM1(client.m1), isTrue);
    expect(client.verifyM2(server.m2), isTrue);
    expect(client.sessionKey, server.sessionKey);
    expect(client.sessionKey.length, 32);
  });

  test('wrong PIN: server rejects M1', () {
    final (client, server) = exchange('000000', '123456');
    expect(server.verifyM1(client.m1), isFalse);
  });

  test('sessions use fresh keys', () {
    final (c1, s1) = exchange('123456', '123456');
    final (c2, s2) = exchange('123456', '123456');
    s1.verifyM1(c1.m1);
    s2.verifyM1(c2.m1);
    expect(c1.sessionKey, isNot(c2.sessionKey));
  });

  test('A == 0 mod N is rejected', () {
    final server = SrpServerSession(createSrpVerifier('123456'));
    expect(() => server.receiveA(BigInt.zero), throwsA(isA<SrpException>()));
  });

  test('B == 0 mod N is rejected', () {
    final client = SrpClientSession('123456');
    expect(() => client.receiveB(Uint8List(16), BigInt.zero),
        throwsA(isA<SrpException>()));
  });

  test('hex helpers round trip', () {
    final v = BigInt.parse('deadbeef', radix: 16);
    expect(fromHex(toHex(v)), v);
    expect(hexToBytes(bytesToHex([1, 2, 255])), [1, 2, 255]);
  });

  test('messageMac depends on key, label and payload', () {
    final k1 = Uint8List.fromList(List.filled(32, 1));
    final k2 = Uint8List.fromList(List.filled(32, 2));
    final a = messageMac(k1, 'offer', 'sdp');
    expect(macEquals(a, messageMac(k1, 'offer', 'sdp')), isTrue);
    expect(macEquals(a, messageMac(k2, 'offer', 'sdp')), isFalse);
    expect(macEquals(a, messageMac(k1, 'answer', 'sdp')), isFalse);
    expect(macEquals(a, messageMac(k1, 'offer', 'sdp2')), isFalse);
  });

  test('group is 2048-bit', () {
    final v = createSrpVerifier('x');
    expect(v.verifier.bitLength, lessThanOrEqualTo(2048));
  });
}
