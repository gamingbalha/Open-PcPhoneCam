# PCPhoneCam – Design Spec

Date: 2026-10-11 · Status: draft for review · License: MIT

## 1. Goal

Turn an Android phone into a webcam for a PC. Built for the author's own use,
published on GitHub so others can install and use it.

Success criteria:
- PC app shows the phone's live video (and audio) with low latency.
- Only a PC that knows the phone's PIN can connect; the stream is encrypted.
- Easy install: APK for Android, portable download for Windows/Linux.
- Phase 2: the feed is selectable as a camera in other apps (virtual camera).

## 2. Platforms

| Part | Platforms (now) | Later |
|---|---|---|
| Phone app (sender) | Android | iOS |
| PC app (receiver) | Windows, Linux | – |

Framework: Flutter (Dart). The target device supports 8K24 / 4K120, so the
design must not cap resolution or frame rate below the camera's capability.

## 3. Scope

In scope (v1):
- Video + audio streaming over Wi-Fi (same network) via WebRTC.
- Automatic discovery of the phone on the LAN (mDNS).
- PIN-based access control with encrypted session.
- Settings controllable from both phone and PC: resolution, frame rate,
  front/back camera, orientation (portrait, landscape, reverse of each),
  audio on/off.
- Distribution via GitHub Releases, built by GitHub Actions.

Out of scope for v1 (planned):
- USB transport (same WebRTC over USB tethering / adb reverse).
- Custom high-performance transport (HEVC from hardware encoder) for
  4K120 / 8K where WebRTC cannot reach them.
- Virtual camera on the PC (DirectShow/Media Foundation on Windows,
  v4l2loopback on Linux).
- iOS phone app.

## 4. Architecture

Single repo, Dart workspace, three packages:

- `core` – shared: `Transport` interface, stream settings model, signaling
  and control messages, discovery, PIN handshake.
- `phone_app` – Android: camera/mic capture, camera capability query,
  settings UI, sender, foreground service (keeps streaming with screen off).
- `pc_app` – Windows/Linux: phone discovery list, PIN entry, receiver,
  video view, fullscreen, remote settings controls.

### Transport abstraction

The apps talk only to `Transport` (connect, start/stop, apply settings,
video/audio out, connection state). Backends:

1. `WebRtcTransport` – v1, via `flutter_webrtc`.
2. `HighPerfTransport` – later, optional fast path for capable devices;
   falls back to WebRTC when phone or PC does not support it.

## 5. Connection flow (v1)

1. Phone advertises `_pcphonecam._tcp` via mDNS and runs a small WebSocket
   signaling server.
2. PC lists discovered phones; user selects one and enters the PIN shown on
   the phone.
3. PIN handshake (challenge-response; the PIN is never sent) authenticates
   both sides and binds to the WebRTC session fingerprint.
4. WebRTC offer/answer is exchanged over the authenticated signaling channel.
5. Media flows peer to peer (DTLS-SRTP encrypted). A data channel carries
   control messages.

## 6. Security

- Media is always encrypted (DTLS-SRTP).
- No stream and no control access without a successful PIN handshake.
- Signaling messages after the handshake are authenticated with a key
  derived from the PIN exchange; the session fingerprint is bound to it
  to prevent man-in-the-middle.
- Failed-attempt lockout with PIN rotation to resist brute force.
- Optional "remember this PC" stores a per-PC key on the phone; without it,
  the PIN is required on every connection.
- Open point for implementation: choose the concrete PAKE/HMAC scheme and
  PIN length (default proposal: 6 digits + lockout) in the plan.

## 7. Settings and control

- Both apps expose: resolution, frame rate, camera (front/back),
  orientation (portrait / landscape / portrait reverse / landscape reverse),
  audio on/off.
- PC sends change requests over the control channel; the phone validates
  against supported camera modes, applies, and reports the effective state.
  The phone is the authority.
- The phone queries its camera capabilities (Camera2) and only offers
  supported modes.
- If the receiver cannot keep up, quality steps down automatically and the
  UI shows a hint.

## 8. Error handling

- Network drop: automatic reconnect on both sides; PC shows "Reconnecting…".
- App backgrounded / call: foreground service keeps streaming.
- Camera busy (other app): clear message on phone and PC.
- Invalid settings request: rejected with the reason; current state kept.
- Wrong PIN: error, counted toward lockout.

## 9. Testing

- Unit tests for `core` (settings model, messages, handshake, discovery
  parsing).
- Fake `Transport` for app-logic tests without camera/network.
- Manual hardware checklist: phone ↔ Windows, phone ↔ Linux; latency,
  reconnect, wrong PIN, settings changes from both sides.

## 10. Distribution

- Android: APK on GitHub Releases (requires "install unknown apps").
- Windows: portable ZIP (run the `.exe`, no installer). Unsigned, so
  SmartScreen warns; documented in README. Installer optional later.
- Linux: portable tar.gz; AppImage optional later.
- GitHub Actions builds all artifacts on release tags.
- Repo includes MIT `LICENSE` and a README with install and usage steps.
