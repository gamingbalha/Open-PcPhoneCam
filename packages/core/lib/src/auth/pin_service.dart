import 'dart:async';
import 'dart:math';

import '../crypto/srp.dart';

abstract interface class AttemptGuard {
  bool get isLockedOut;
  int? get retryAfterSeconds;
  void recordFailure();
  void recordSuccess();
}

class PinService implements AttemptGuard {
  PinService({
    Random? random,
    DateTime Function()? now,
    this.maxAttempts = 5,
    this.lockout = const Duration(seconds: 60),
    this.maxLockout = const Duration(hours: 1),
    this.digits = 6,
  })  : _random = random ?? Random.secure(),
        _now = now ?? DateTime.now {
    rotate();
  }

  final Random _random;
  final DateTime Function() _now;
  final int maxAttempts;

  /// Base lockout; doubles for every consecutive lockout epoch without a
  /// successful PIN login in between, capped at [maxLockout].
  final Duration lockout;
  final Duration maxLockout;
  final int digits;

  late String _pin;
  late SrpVerifier _verifier;
  int _failures = 0;
  int _epochs = 0; // consecutive lockouts since the last successful PIN login
  DateTime? _lockedUntil;
  final _changes = StreamController<void>.broadcast();

  String get pin => _pin;
  SrpVerifier get verifier => _verifier;
  Stream<void> get changes => _changes.stream;

  void rotate() {
    final max = pow(10, digits).toInt();
    _pin = _random.nextInt(max).toString().padLeft(digits, '0');
    _verifier = createSrpVerifier(_pin, random: _random);
    _failures = 0;
    _changes.add(null);
  }

  @override
  bool get isLockedOut {
    final until = _lockedUntil;
    if (until == null) return false;
    if (_now().isBefore(until)) return true;
    _lockedUntil = null;
    return false;
  }

  @override
  int? get retryAfterSeconds {
    if (!isLockedOut) return null;
    return _lockedUntil!.difference(_now()).inSeconds.clamp(1, 1 << 30);
  }

  @override
  void recordFailure() {
    _failures++;
    if (_failures >= maxAttempts) {
      _lockedUntil = _now().add(_durationForEpoch(_epochs));
      _epochs++;
      rotate();
    }
  }

  Duration _durationForEpoch(int epoch) {
    var d = lockout;
    for (var i = 0; i < epoch && d < maxLockout; i++) {
      d *= 2;
    }
    return d > maxLockout ? maxLockout : d;
  }

  @override
  void recordSuccess() {
    _failures = 0;
    _epochs = 0;
  }
}
