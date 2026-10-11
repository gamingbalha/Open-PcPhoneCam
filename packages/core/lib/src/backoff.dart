class Backoff {
  Backoff({
    this.steps = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 15),
    ],
  }) : assert(steps.isNotEmpty, 'steps must not be empty');

  final List<Duration> steps;
  int _i = 0;

  Duration next() {
    final d = steps[_i];
    if (_i < steps.length - 1) _i++;
    return d;
  }

  void reset() => _i = 0;
}
