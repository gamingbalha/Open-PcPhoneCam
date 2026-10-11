import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:pcphonecam_core/testing.dart';

void main() {
  late PinService pin;
  late TrustedStore trusted;

  SrpVerifier? lookup(String id) =>
      id == pinCredentialId ? pin.verifier : trusted.lookup(id);

  setUp(() {
    pin = PinService(maxAttempts: 3);
    trusted = TrustedStore(MemoryKeyValueStore());
  });

  Future<(ServerAuthResult?, Object?, Uint8List?)> attempt(
      String id, String secret) async {
    final (a, b) = MemoryChannel.pair();
    // Handle the server future eagerly so a server-side AuthException is never
    // reported as unhandled while the client is still being awaited.
    final server = runServerHandshake(a, lookup: lookup, guard: pin)
        .then<ServerAuthResult?>((r) => r, onError: (_) => null);
    ServerAuthResult? sr;
    Object? err;
    Uint8List? key;
    try {
      key = await runClientHandshake(b, credentialId: id, secret: secret);
    } catch (e) {
      err = e;
    }
    sr = await server;
    return (sr, err, key);
  }

  test('correct PIN yields identical session keys', () async {
    final (sr, err, key) = await attempt(pinCredentialId, pin.pin);
    expect(err, isNull);
    expect(sr!.sessionKey, key);
    expect(sr.credentialId, pinCredentialId);
  });

  test('wrong PIN: client gets bad_credentials', () async {
    final (_, err, _) = await attempt(pinCredentialId, '999999x');
    expect((err as AuthException).reason, 'bad_credentials');
  });

  test('unknown credential id looks like bad credentials', () async {
    final (_, err, _) = await attempt('ghost', 'whatever');
    expect((err as AuthException).reason, 'bad_credentials');
  });

  test('trusted secret authenticates', () async {
    final g = await trusted.add('PC');
    final (sr, err, key) = await attempt(g.id, g.secret);
    expect(err, isNull);
    expect(sr!.credentialId, g.id);
    expect(sr.sessionKey, key);
  });

  test('three wrong PINs lock out and rotate PIN (review focus 1)', () async {
    final first = pin.pin;
    for (var i = 0; i < 3; i++) {
      await attempt(pinCredentialId, 'wrong$i');
    }
    expect(pin.isLockedOut, isTrue);
    final (_, err, _) = await attempt(pinCredentialId, first);
    final e = err as AuthException;
    expect(e.reason, 'locked_out');
    expect(e.retryAfterSeconds, isNotNull);
  });

  test('server: non-hex M1 yields AuthFail(protocol), no raw exception',
      () async {
    final (a, b) = MemoryChannel.pair();
    final server = runServerHandshake(a, lookup: lookup, guard: pin);
    final serverResult = expectLater(
        server,
        throwsA(isA<AuthException>()
            .having((e) => e.reason, 'reason', 'protocol')));
    b.send(AuthA(pinCredentialId, toHex(SrpClientSession('x').A)));
    expect(await b.receive(), isA<AuthB>());
    b.send(const AuthM1('not-hex!'));
    final reply = await b.receive();
    expect(reply, isA<AuthFail>());
    expect((reply as AuthFail).reason, 'protocol');
    await serverResult;
  });

  test('client: non-hex salt/B throws AuthException(protocol)', () async {
    final (a, b) = MemoryChannel.pair();
    final client =
        runClientHandshake(b, credentialId: pinCredentialId, secret: '123456');
    final clientResult = expectLater(
        client,
        throwsA(isA<AuthException>()
            .having((e) => e.reason, 'reason', 'protocol')));
    expect(await a.receive(), isA<AuthA>());
    a.send(const AuthB('zz', 'not-hex!'));
    await clientResult;
  });
}
