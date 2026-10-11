import 'models.dart';

/// Heuristic H.264/VP8-class bitrate: ~0.07 bit per pixel per frame, clamped.
/// 1080p30 ≈ 4.4 Mbit/s, 4K60 ≈ 35 Mbit/s, 8K24 ≈ 93 Mbit/s.
int targetBitrateBps(StreamSettings s) {
  final raw = (s.width * s.height * s.fps * 0.07).round();
  return raw.clamp(1000000, 100000000);
}
