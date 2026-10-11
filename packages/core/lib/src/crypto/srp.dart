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

BigInt _x(Uint8List salt, String secret) =>
    _big(_hash([salt, _hash([_identity.codeUnits, ':'.codeUnits, secret.codeUnits])]));

SrpVerifier createSrpVerifier(String secret, {Random? random}) {
  final r = random ?? Random.secure();
  final salt = Uint8List.fromList(List.generate(16, (_) => r.nextInt(256)));
  return SrpVerifier(salt, _g.modPow(_x(salt, secret), _n));
}

BigInt _u(BigInt a, BigInt b) => _big(_hash([_pad(a), _pad(b)]));

Uint8List _key(BigInt s) => _hash([_pad(s)]);

BigInt _m1(BigInt a, BigInt b, Uint8List key) =>
    _big(_hash(['M1'.codeUnits, _pad(a), _pad(b), key]));

BigInt _m2(BigInt a, BigInt m1, Uint8List key) =>
    _big(_hash(['M2'.codeUnits, _pad(a), _pad(m1), key]));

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
  Uint8List? _sessionKey;

  void receiveA(BigInt a) {
    if (a % _n == BigInt.zero) throw SrpException('invalid A');
    final u = _u(a, B);
    if (u == BigInt.zero) throw SrpException('invalid u');
    final s = (a * _v.verifier.modPow(u, _n) % _n).modPow(_b, _n);
    _a = a;
    _sessionKey = _key(s);
  }

  bool verifyM1(BigInt m1) {
    final key = _sessionKey;
    if (key == null) return false;
    return m1 == _m1(_a!, B, key);
  }

  BigInt get m2 => _m2(_a!, _m1(_a!, B, _sessionKey!), _sessionKey!);

  Uint8List get sessionKey => _sessionKey!;
}

class SrpClientSession {
  SrpClientSession(this._secret, {Random? random}) {
    _a = _randomBig(random ?? Random.secure());
    A = _g.modPow(_a, _n);
  }

  final String _secret;
  late final BigInt _a;
  late final BigInt A;
  BigInt? _b;
  Uint8List? _sessionKey;

  void receiveB(Uint8List salt, BigInt b) {
    if (b % _n == BigInt.zero) throw SrpException('invalid B');
    final u = _u(A, b);
    if (u == BigInt.zero) throw SrpException('invalid u');
    final x = _x(salt, _secret);
    final base = (b - _k * _g.modPow(x, _n)) % _n;
    final s = base.modPow(_a + u * x, _n);
    _b = b;
    _sessionKey = _key(s);
  }

  BigInt get m1 => _m1(A, _b!, _sessionKey!);

  bool verifyM2(BigInt m2) => m2 == _m2(A, m1, _sessionKey!);

  Uint8List get sessionKey => _sessionKey!;
}

String toHex(BigInt v) => v.toRadixString(16);
BigInt fromHex(String s) => BigInt.parse(s, radix: 16);

String bytesToHex(List<int> b) =>
    b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();

Uint8List hexToBytes(String s) {
  if (s.length.isOdd) throw const FormatException('odd hex length');
  return Uint8List.fromList([
    for (var i = 0; i < s.length; i += 2)
      int.parse(s.substring(i, i + 2), radix: 16),
  ]);
}

String messageMac(Uint8List key, String label, String payload) {
  final h = Hmac(sha256, key);
  return bytesToHex(h.convert([...label.codeUnits, 0, ...payload.codeUnits]).bytes);
}

bool macEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}
