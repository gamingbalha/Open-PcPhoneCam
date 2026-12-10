import 'models.dart';

/// Upper bitrate cap: ~0.15 bit per pixel per frame, clamped. Generous for a
/// LAN (WebRTC's bandwidth estimate still adapts below it); at 0.07 the phone
/// hit the cap and the encoder dropped 1080p to 720p.
/// 1080p30 ≈ 9.3 Mbit/s, 4K30 ≈ 37 Mbit/s, 4K60 ≈ 75 Mbit/s.
int targetBitrateBps(StreamSettings s) {
  final raw = (s.width * s.height * s.fps * 0.15).round();
  return raw.clamp(1000000, 100000000);
}
