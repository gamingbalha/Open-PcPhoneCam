import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../auth/pin_service.dart';
import '../crypto/srp.dart';
import '../messages.dart';
import 'channel.dart';

const String pinCredentialId = 'pin';

/// How long the server waits for each handshake message from an
/// unauthenticated peer before giving up (the caller then closes the socket).
const Duration handshakeReceiveTimeout = Duration(seconds: 15);

typedef CredentialLookup = SrpVerifier? Function(String credentialId);

class ServerAuthResult {
  ServerAuthResult(this.sessionKey, this.credentialId);
  final Uint8List sessionKey;
  final String credentialId;
}

class AuthException implements Exception {
  AuthException(this.reason, {this.retryAfterSeconds});
  final String reason;
  final int? retryAfterSeconds;
  @override
  String toString() => 'AuthException($reason, retryAfter: $retryAfterSeconds)';
}

// Unknown credential ids get a dummy verifier so the response is
// indistinguishable from a wrong secret. The salt is derived per id from a
// per-process random key: stable for a given id (like a real credential's
// salt) yet different between ids.
final Uint8List _dummySaltKey = () {
  final r = Random.secure();
  return Uint8List.fromList(List<int>.generate(32, (_) => r.nextInt(256)));
}();
final BigInt _dummyVerifierValue =
    createSrpVerifier('unknown-credential-dummy').verifier;

SrpVerifier _dummyFor(String credentialId) {
  final mac = Hmac(sha256, _dummySaltKey).convert(utf8.encode(credentialId));
  return SrpVerifier(
      Uint8List.fromList(mac.bytes.sublist(0, 16)), _dummyVerifierValue);
}

Future<ServerAuthResult> runServerHandshake(
  MessageChannel ch, {
  required CredentialLookup lookup,
  required AttemptGuard guard,
  Duration receiveTimeout = handshakeReceiveTimeout,
}) async {
  final first = await ch.receive(timeout: receiveTimeout);
  if (first is! AuthA) {
    ch.send(const AuthFail('protocol'));
    throw AuthException('protocol');
  }
  if (guard.isLockedOut) {
    ch.send(AuthFail('locked_out', retryAfterSeconds: guard.retryAfterSeconds));
    throw AuthException('locked_out', retryAfterSeconds: guard.retryAfterSeconds);
  }

  final found = lookup(first.credentialId);
  final known = found != null;
  final verifier = found ?? _dummyFor(first.credentialId);
  final session = SrpServerSession(verifier);
  try {
    session.receiveA(fromHex(first.a));
  } on SrpException {
    guard.recordFailure();
    ch.send(const AuthFail('bad_credentials'));
    throw AuthException('bad_credentials');
  } on FormatException {
    ch.send(const AuthFail('protocol'));
    throw AuthException('protocol');
  }
  ch.send(AuthB(bytesToHex(verifier.salt), toHex(session.B)));

  final m1 = await ch.receive(timeout: receiveTimeout);
  if (m1 is! AuthM1) {
    ch.send(const AuthFail('protocol'));
    throw AuthException('protocol');
  }
  final BigInt m1Value;
  try {
    m1Value = fromHex(m1.m1);
  } on FormatException {
    ch.send(const AuthFail('protocol'));
    throw AuthException('protocol');
  }
  // No await from here through recordFailure/recordSuccess: re-check lockout
  // and that the credential was not rotated/removed since A was accepted, so
  // parallel connections cannot bypass a lockout or use a stale verifier.
  if (guard.isLockedOut) {
    ch.send(AuthFail('locked_out', retryAfterSeconds: guard.retryAfterSeconds));
    throw AuthException('locked_out', retryAfterSeconds: guard.retryAfterSeconds);
  }
  final current = lookup(first.credentialId);
  final stale = known ? !identical(current, found) : current != null;
  final ok = !stale && session.verifyM1(m1Value);
  if (!ok || !known) {
    guard.recordFailure();
    if (guard.isLockedOut) {
      ch.send(
          AuthFail('locked_out', retryAfterSeconds: guard.retryAfterSeconds));
      throw AuthException('locked_out',
          retryAfterSeconds: guard.retryAfterSeconds);
    }
    ch.send(const AuthFail('bad_credentials'));
    throw AuthException('bad_credentials');
  }
  // A trusted-token login must not reset the PIN failure counter.
  if (first.credentialId == pinCredentialId) guard.recordSuccess();
  ch.send(AuthM2(toHex(session.m2)));
  return ServerAuthResult(session.sessionKey, first.credentialId);
}

Future<Uint8List> runClientHandshake(
  MessageChannel ch, {
  required String credentialId,
  required String secret,
}) async {
  final session = SrpClientSession(secret);
  ch.send(AuthA(credentialId, toHex(session.A)));

  final b = await ch.receive();
  if (b is AuthFail) {
    throw AuthException(b.reason, retryAfterSeconds: b.retryAfterSeconds);
  }
  if (b is! AuthB) throw AuthException('protocol');
  try {
    session.receiveB(hexToBytes(b.salt), fromHex(b.b));
  } on SrpException {
    throw AuthException('protocol');
  } on FormatException {
    throw AuthException('protocol');
  }
  ch.send(AuthM1(toHex(session.m1)));

  final m2 = await ch.receive();
  if (m2 is AuthFail) {
    throw AuthException(m2.reason, retryAfterSeconds: m2.retryAfterSeconds);
  }
  if (m2 is! AuthM2) throw AuthException('protocol');
  final bool verified;
  try {
    verified = session.verifyM2(fromHex(m2.m2));
  } on FormatException {
    throw AuthException('protocol');
  }
  if (!verified) throw AuthException('protocol');
  return session.sessionKey;
}
