import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:pcphonecam_core/testing.dart';

class _CountingGuard implements AttemptGuard {
  int failures = 0;
  int successes = 0;
  @override
  bool get isLockedOut => false;
  @override
  int? get retryAfterSeconds => null;
  @override
  void recordFailure() => failures++;
  @override
  void recordSuccess() => successes++;
}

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
      String id, String secret,
      {AttemptGuard? guard}) async {
    final (a, b) = MemoryChannel.pair();
    // Handle the server future eagerly so a server-side AuthException is never
    // reported as unhandled while the client is still being awaited.
    final server = runServerHandshake(a, lookup: lookup, guard: guard ?? pin)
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

  test('three wrong PINs lock out; PIN rotates; old PIN dead (review focus 1)',
      () async {
    var clock = DateTime(2026, 1, 1);
    pin = PinService(maxAttempts: 3, now: () => clock, random: Random(42));
    final first = pin.pin;
    final reasons = <String>[];
    for (var i = 0; i < 3; i++) {
      final (_, err, _) = await attempt(pinCredentialId, 'wrong$i');
      reasons.add((err as AuthException).reason);
    }
    expect(reasons, ['bad_credentials', 'bad_credentials', 'locked_out']);
    expect(pin.isLockedOut, isTrue);
    final (_, lockedErr, _) = await attempt(pinCredentialId, first);
    final e = lockedErr as AuthException;
    expect(e.reason, 'locked_out');
    expect(e.retryAfterSeconds, isNotNull);

    clock = clock.add(const Duration(seconds: 61));
    expect(pin.isLockedOut, isFalse);
    expect(pin.pin, isNot(first));
    final (_, oldErr, _) = await attempt(pinCredentialId, first);
    expect((oldErr as AuthException).reason, 'bad_credentials');
    final (sr, err, key) = await attempt(pinCredentialId, pin.pin);
    expect(err, isNull);
    expect(sr!.sessionKey, key);
  });

  test('parallel connections cannot use the rotated-away PIN (C-1)', () async {
    pin = PinService(maxAttempts: 3, random: Random(7));
    final oldPin = pin.pin;
    final secrets = ['wrong0', 'wrong1', 'wrong2', 'wrong3', oldPin];
    final n = secrets.length; // maxAttempts + 2

    final chans = <MemoryChannel>[];
    final servers = <Future<ServerAuthResult?>>[];
    final clients = <SrpClientSession>[];
    for (var i = 0; i < n; i++) {
      final (a, b) = MemoryChannel.pair();
      servers.add(runServerHandshake(a, lookup: lookup, guard: pin)
          .then<ServerAuthResult?>((r) => r, onError: (_) => null));
      final c = SrpClientSession(secrets[i]);
      b.send(AuthA(pinCredentialId, toHex(c.A)));
      chans.add(b);
      clients.add(c);
    }
    for (var i = 0; i < n; i++) {
      final m = await chans[i].receive() as AuthB;
      clients[i].receiveB(hexToBytes(m.salt), fromHex(m.b));
    }
    final replies = <Message>[];
    for (var i = 0; i < n; i++) {
      chans[i].send(AuthM1(toHex(clients[i].m1)));
      replies.add(await chans[i].receive());
    }
    final results = await Future.wait(servers);
    expect(replies.last, isA<AuthFail>());
    expect(results.last, isNull);
    expect(pin.pin, isNot(oldPin));
  });

  test('unknown-credential salts: per-id, stable, differ from known (I-2)',
      () async {
    Future<String> saltFor(String id) async {
      final (a, b) = MemoryChannel.pair();
      final server = runServerHandshake(a, lookup: lookup, guard: pin)
          .then<ServerAuthResult?>((r) => r, onError: (_) => null);
      b.send(AuthA(id, toHex(SrpClientSession('x').A)));
      final m = await b.receive() as AuthB;
      await b.close();
      await server;
      return m.salt;
    }

    final s1 = await saltFor('ghost1');
    final s2 = await saltFor('ghost2');
    final s1again = await saltFor('ghost1');
    final known = await saltFor(pinCredentialId);
    expect(s1, isNot(s2));
    expect(s1, s1again);
    expect(known, isNot(s1));
    expect(known, bytesToHex(pin.verifier.salt));
  });

  test('MemoryChannel.close completes when nobody received (M-7)', () async {
    final (a, _) = MemoryChannel.pair();
    await a.close().timeout(const Duration(seconds: 2));
  });

  test('A == 0 counts exactly one failure (M-9)', () async {
    final g = _CountingGuard();
    final (a, b) = MemoryChannel.pair();
    final server = runServerHandshake(a, lookup: lookup, guard: g)
        .then<Object?>((r) => r, onError: (e) => e);
    b.send(const AuthA(pinCredentialId, '0'));
    final reply = await b.receive() as AuthFail;
    expect(reply.reason, 'bad_credentials');
    expect((await server as AuthException).reason, 'bad_credentials');
    expect(g.failures, 1);
  });

  test('first message not AuthA -> protocol (M-9)', () async {
    final g = _CountingGuard();
    final (a, b) = MemoryChannel.pair();
    final server = runServerHandshake(a, lookup: lookup, guard: g)
        .then<Object?>((r) => r, onError: (e) => e);
    b.send(const AuthM1('00'));
    final reply = await b.receive() as AuthFail;
    expect(reply.reason, 'protocol');
    expect((await server as AuthException).reason, 'protocol');
    expect(g.failures, 0);
  });

  test('unknown id: bad_credentials with exactly one failure (M-9)',
      () async {
    final g = _CountingGuard();
    final (_, err, _) = await attempt('ghost', 'any', guard: g);
    expect((err as AuthException).reason, 'bad_credentials');
    expect(g.failures, 1);
  });

  test('trusted login does not reset the PIN failure counter (M-4)',
      () async {
    final g = _CountingGuard();
    final t = await trusted.add('PC');
    final (_, err, _) = await attempt(t.id, t.secret, guard: g);
    expect(err, isNull);
    expect(g.successes, 0);
    final (_, err2, _) = await attempt(pinCredentialId, pin.pin, guard: g);
    expect(err2, isNull);
    expect(g.successes, 1);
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
