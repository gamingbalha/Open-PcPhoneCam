import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:pointycastle/srp/srp6_standard_groups.dart';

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
    expect(s1.verifyM1(c1.m1), isTrue);
    expect(s2.verifyM1(c2.m1), isTrue);
    expect(c1.verifyM2(s1.m2), isTrue);
    expect(c2.verifyM2(s2.m2), isTrue);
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
    expect(SRP6StandardGroups.rfc5054_2048.N.bitLength, 2048);
  });

  group('state gating', () {
    test('server m2/sessionKey throw before verifyM1', () {
      final (client, server) = exchange('123456', '123456');
      expect(() => server.m2, throwsStateError);
      expect(() => server.sessionKey, throwsStateError);
      expect(client.m1, isNotNull);
    });

    test('server m2/sessionKey throw after failed verifyM1', () {
      final (client, server) = exchange('000000', '123456');
      expect(server.verifyM1(client.m1), isFalse);
      expect(() => server.m2, throwsStateError);
      expect(() => server.sessionKey, throwsStateError);
    });

    test('second verifyM1 returns false even with correct M1', () {
      final (client, server) = exchange('123456', '123456');
      final m1 = client.m1;
      expect(server.verifyM1(m1), isTrue);
      expect(server.verifyM1(m1), isFalse);
    });

    test('failed verifyM1 kills session: correct M1 afterwards fails', () {
      final (client, server) = exchange('123456', '123456');
      expect(server.verifyM1(BigInt.one), isFalse);
      expect(server.verifyM1(client.m1), isFalse);
      expect(() => server.sessionKey, throwsStateError);
    });

    test('second receiveA throws', () {
      final server = SrpServerSession(createSrpVerifier('123456'));
      final client = SrpClientSession('123456');
      server.receiveA(client.A);
      expect(() => server.receiveA(client.A), throwsA(isA<SrpException>()));
    });

    test('verifyM1 before receiveA is false', () {
      final server = SrpServerSession(createSrpVerifier('123456'));
      expect(server.verifyM1(BigInt.one), isFalse);
    });

    test('client rejects wrong M2 and stays unauthenticated', () {
      final (client, server) = exchange('123456', '123456');
      expect(server.verifyM1(client.m1), isTrue);
      final m2 = server.m2;
      expect(client.verifyM2(m2 + BigInt.one), isFalse);
      expect(client.verifyM2(m2), isFalse);
      expect(() => client.sessionKey, throwsStateError);
    });

    test('client m1/sessionKey throw before receiveB / verifyM2', () {
      final client = SrpClientSession('123456');
      expect(() => client.m1, throwsStateError);
      expect(() => client.sessionKey, throwsStateError);
      final (c, s) = exchange('123456', '123456');
      s.verifyM1(c.m1);
      expect(() => c.sessionKey, throwsStateError);
    });
  });

  group('input validation', () {
    final n = SRP6StandardGroups.rfc5054_2048.N;

    test('A == N, A > N and negative A are rejected', () {
      final server = SrpServerSession(createSrpVerifier('123456'));
      expect(() => server.receiveA(n), throwsA(isA<SrpException>()));
      expect(() => server.receiveA(n + BigInt.one),
          throwsA(isA<SrpException>()));
      expect(
          () => server.receiveA(-BigInt.one), throwsA(isA<SrpException>()));
    });

    test('B == N and negative B are rejected', () {
      final client = SrpClientSession('123456');
      expect(() => client.receiveB(Uint8List(16), n),
          throwsA(isA<SrpException>()));
      expect(() => client.receiveB(Uint8List(16), -BigInt.one),
          throwsA(isA<SrpException>()));
    });

    test('fromHex / hexToBytes reject signs, whitespace, junk', () {
      expect(() => fromHex('-1'), throwsFormatException);
      expect(() => fromHex('+1'), throwsFormatException);
      expect(() => fromHex(' 1'), throwsFormatException);
      expect(() => fromHex(''), throwsFormatException);
      expect(() => hexToBytes('-1'), throwsFormatException);
      expect(() => hexToBytes('0 '), throwsFormatException);
      expect(() => hexToBytes('abc'), throwsFormatException);
      expect(hexToBytes('0aFF'), [10, 255]);
    });

    test('non-ASCII PIN works (utf8)', () {
      final (client, server) = exchange('pässwörd', 'pässwörd');
      expect(server.verifyM1(client.m1), isTrue);
    });
  });
}
