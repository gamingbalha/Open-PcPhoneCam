import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/srp/srp6_standard_groups.dart'
    show SRP6StandardGroups;

final BigInt _n = SRP6StandardGroups.rfc5054_2048.N;
final BigInt _g = SRP6StandardGroups.rfc5054_2048.g;
const int _len = 256; // 2048-bit group
const String _identity = 'pcphonecam';

class SrpException implements Exception {
  SrpException(this.message);
  final String message;
  @override
  String toString() => 'SrpException: $message';
}

class SrpVerifier {
  const SrpVerifier(this.salt, this.verifier);
  final Uint8List salt;
  final BigInt verifier;
}

Uint8List _pad(BigInt v) {
  final out = Uint8List(_len);
  var x = v;
  final mask = BigInt.from(0xff);
  for (var i = _len - 1; i >= 0; i--) {
    out[i] = (x & mask).toInt();
    x >>= 8;
  }
  return out;
}

BigInt _big(List<int> b) {
  var r = BigInt.zero;
  for (final x in b) {
    r = (r << 8) | BigInt.from(x);
  }
  return r;
}

Uint8List _hash(List<List<int>> parts) =>
    Uint8List.fromList(sha256.convert([for (final p in parts) ...p]).bytes);

BigInt _randomBig(Random r) {
  final bytes = Uint8List.fromList(List.generate(32, (_) => r.nextInt(256)));
  return _big(bytes);
}

final BigInt _k = _big(_hash([_pad(_n), _pad(_g)]));

BigInt _x(Uint8List salt, String secret) => _big(_hash([
      salt,
      _hash([utf8.encode(_identity), utf8.encode(':'), utf8.encode(secret)]),
    ]));

SrpVerifier createSrpVerifier(String secret, {Random? random}) {
  final r = random ?? Random.secure();
  final salt = Uint8List.fromList(List.generate(16, (_) => r.nextInt(256)));
  return SrpVerifier(salt, _g.modPow(_x(salt, secret), _n));
}

BigInt _u(BigInt a, BigInt b) => _big(_hash([_pad(a), _pad(b)]));

Uint8List _key(BigInt s) => _hash([_pad(s)]);

BigInt _m1(BigInt a, BigInt b, Uint8List key) =>
    _big(_hash([utf8.encode('M1'), _pad(a), _pad(b), key]));

BigInt _m2(BigInt a, BigInt m1, Uint8List key) =>
    _big(_hash([utf8.encode('M2'), _pad(a), _pad(m1), key]));

/// Constant-time comparison of two evidence values (SHA-256 outputs).
/// Candidates that are negative or wider than 256 bits never match.
bool _evidenceEquals(BigInt candidate, BigInt expected) {
  final okRange = !candidate.isNegative && candidate.bitLength <= 256;
  final a = _pad(okRange ? candidate : BigInt.zero);
  final b = _pad(expected);
  var diff = okRange ? 0 : 1;
  for (var i = 0; i < _len; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

bool _inRange(BigInt v) => v > BigInt.zero && v < _n;

/// Server side of the handshake. State machine:
/// construct -> receiveA (once) -> verifyM1 (once) -> m2 / sessionKey.
/// m2 and sessionKey are only available after verifyM1 returned true; a
/// failed verifyM1 kills the session, so each session allows one PIN guess.
class SrpServerSession {
  SrpServerSession(this._v, {Random? random}) {
    final r = random ?? Random.secure();
    _b = _randomBig(r);
    B = (_k * _v.verifier + _g.modPow(_b, _n)) % _n;
  }

  final SrpVerifier _v;
  late final BigInt _b;
  late final BigInt B;
  BigInt? _a;
  Uint8List? _sk;
  bool _m1Evaluated = false;
  bool _verified = false;

  void receiveA(BigInt a) {
    if (_a != null) throw SrpException('A already received');
    if (!_inRange(a)) throw SrpException('invalid A');
    final u = _u(a, B);
    if (u == BigInt.zero) throw SrpException('invalid u');
    final s = (a * _v.verifier.modPow(u, _n) % _n).modPow(_b, _n);
    _a = a;
    _sk = _key(s);
  }

  bool verifyM1(BigInt m1) {
    final key = _sk;
    if (key == null || _m1Evaluated) return false;
    _m1Evaluated = true;
    _verified = _evidenceEquals(m1, _m1(_a!, B, key));
    return _verified;
  }

  BigInt get m2 {
    if (!_verified) throw StateError('M1 not verified');
    return _m2(_a!, _m1(_a!, B, _sk!), _sk!);
  }

  Uint8List get sessionKey {
    if (!_verified) throw StateError('M1 not verified');
    return _sk!;
  }
}

/// Client side: receiveB -> m1 -> verifyM2 (once) -> sessionKey.
/// The server is not authenticated until verifyM2 returns true, so
/// sessionKey throws StateError before that.
class SrpClientSession {
  SrpClientSession(this._secret, {Random? random}) {
    _a = _randomBig(random ?? Random.secure());
    A = _g.modPow(_a, _n);
  }

  final String _secret;
  late final BigInt _a;
  late final BigInt A;
  BigInt? _b;
  Uint8List? _sk;
  bool _m2Evaluated = false;
  bool _verified = false;

  void receiveB(Uint8List salt, BigInt b) {
    if (_b != null) throw SrpException('B already received');
    if (!_inRange(b)) throw SrpException('invalid B');
    final u = _u(A, b);
    if (u == BigInt.zero) throw SrpException('invalid u');
    final x = _x(salt, _secret);
    final base = (b - _k * _g.modPow(x, _n)) % _n;
    final s = base.modPow(_a + u * x, _n);
    _b = b;
    _sk = _key(s);
  }

  BigInt get m1 {
    final key = _sk;
    if (key == null) throw StateError('receiveB not called');
    return _m1(A, _b!, key);
  }

  bool verifyM2(BigInt m2) {
    final key = _sk;
    if (key == null || _m2Evaluated) return false;
    _m2Evaluated = true;
    _verified = _evidenceEquals(m2, _m2(A, _m1(A, _b!, key), key));
    return _verified;
  }

  Uint8List get sessionKey {
    if (!_verified) throw StateError('server not authenticated');
    return _sk!;
  }
}

String toHex(BigInt v) => v.toRadixString(16);

final RegExp _hexRe = RegExp(r'^[0-9a-fA-F]+$');

BigInt fromHex(String s) {
  if (!_hexRe.hasMatch(s)) throw const FormatException('invalid hex');
  return BigInt.parse(s, radix: 16);
}

String bytesToHex(List<int> b) =>
    b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();

Uint8List hexToBytes(String s) {
  if (s.isNotEmpty && !_hexRe.hasMatch(s)) {
    throw const FormatException('invalid hex');
  }
  if (s.length.isOdd) throw const FormatException('odd hex length');
  return Uint8List.fromList([
    for (var i = 0; i < s.length; i += 2)
      int.parse(s.substring(i, i + 2), radix: 16),
  ]);
}

String messageMac(Uint8List key, String label, String payload) {
  final h = Hmac(sha256, key);
  return bytesToHex(
      h.convert([...utf8.encode(label), 0, ...utf8.encode(payload)]).bytes);
}

bool macEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}
