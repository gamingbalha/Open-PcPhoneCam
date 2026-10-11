# PCPhoneCam v1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An Android phone app streams camera + microphone over Wi-Fi to a Windows/Linux PC app, protected by a PIN and encrypted, with settings controllable from both sides.

**Architecture:** A Dart workspace with a shared `core` package (models, messages, SRP PIN handshake, signaling, `Transport` interface, WebRTC backend) and two Flutter apps. The phone hosts a WebSocket signaling server advertised via mDNS; after an SRP-6a PIN handshake the phone sends a WebRTC offer authenticated with the handshake key; media and a control data channel then flow peer to peer (DTLS-SRTP).

**Tech Stack:** Flutter/Dart (workspace, Dart ≥ 3.6), `flutter_webrtc`, `pointycastle` (SRP group constants), `crypto`, `async`, `nsd` (phone mDNS advertise), `multicast_dns` (PC mDNS browse), `flutter_foreground_task`, `shared_preferences`, Kotlin (Camera2 capability query), GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-10-11-pcphonecam-design.md`

## Global Constraints

- Phone app: Android only now (iOS later). PC app: Windows and Linux. Framework: Flutter.
- License: MIT (`LICENSE` at repo root).
- Media is always encrypted (DTLS-SRTP). No stream and no control access without a successful PIN handshake.
- PIN: 6 digits by default, with failed-attempt lockout and PIN rotation.
- The phone is the authority for settings; it validates every request against supported camera modes and reports the effective state.
- The phone only offers camera modes its camera supports.
- Orientations: portrait, landscape, portrait reverse, landscape reverse. Audio on/off toggle in settings.
- The apps talk to the backend only through the `Transport` interfaces.
- Distribution: APK, portable Windows ZIP, Linux tar.gz, built by GitHub Actions on release tags.
- Out of scope: USB transport, HighPerf transport, virtual camera, iOS.
- Commit messages end with the line `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`.
- Run tests with `flutter test` from the package directory (core and apps are Flutter packages).

## Review Focus

Failure modes the spec implies; each has a test in the owning task.

1. **Repeated wrong PIN** → lockout, PIN rotates, correct old PIN no longer works (Task 4, Task 5).
2. **PC requests an unsupported mode (e.g. 8K120)** → rejected with a reason, current state kept (Task 9).
3. **Tampered or wrongly keyed offer/answer** → rejected, connection closed (Task 3, Task 8).
4. **Malformed, unknown-type, or oversized signaling message** → connection closed, host keeps running (Task 6).
5. **Second PC connects while one is streaming** → refused with `busy`, active stream unaffected (Task 8).

## File Structure

```
LICENSE, README.md, .gitignore, pubspec.yaml            (workspace root)
.github/workflows/release.yml
docs/hardware-checklist.md
packages/core/
  lib/pcphonecam_core.dart            exports pure-Dart API
  lib/webrtc.dart                     exports WebRTC backend (Flutter)
  lib/testing.dart                    exports MemoryChannel, FakeReceiverTransport
  lib/src/models.dart                 StreamSettings, CameraMode, CameraCapabilities, enums
  lib/src/messages.dart               Message sealed class + codec
  lib/src/bitrate.dart                targetBitrateBps
  lib/src/backoff.dart                Backoff
  lib/src/crypto/srp.dart             SRP-6a client/server sessions, verifier, MAC
  lib/src/auth/pin_service.dart       PinService (PIN, lockout, rotation)
  lib/src/auth/trusted_store.dart     TrustedStore (remembered PCs)
  lib/src/signaling/channel.dart      MessageChannel, MemoryChannel, WebSocketMessageChannel
  lib/src/signaling/handshake.dart    ServerHandshake, ClientHandshake, AuthException
  lib/src/signaling/server.dart       SignalingServer
  lib/src/transport.dart              Transport, SenderTransport, ReceiverTransport
  lib/src/webrtc/sender.dart          WebRtcSenderTransport
  lib/src/webrtc/receiver.dart        WebRtcReceiverTransport
  lib/src/discovery.dart              PhoneEndpoint, service constants
apps/phone_app/                       Android app (+ Kotlin CameraCapabilitiesPlugin)
apps/pc_app/                          Windows/Linux app
```

---

### Task 0: Toolchain and repo bootstrap

**Files:**
- Create: `pubspec.yaml`, `.gitignore`, `LICENSE`, `README.md`, `packages/core/`, `apps/phone_app/`, `apps/pc_app/`

**Interfaces:**
- Produces: workspace where `flutter pub get` at the root resolves all three packages; package name `pcphonecam_core`.

- [ ] **Step 1: Install prerequisites (Windows dev machine)**

Install Flutter stable (https://docs.flutter.dev/get-started/install/windows) and add `flutter\bin` to PATH. Install Android Studio (SDK + platform tools + cmdline-tools) and Visual Studio 2022 with the "Desktop development with C++" workload. Then:

```powershell
flutter config --enable-windows-desktop
flutter doctor --android-licenses
flutter doctor
```
Expected: `flutter doctor` shows ✓ for Flutter, Android toolchain, Visual Studio, Connected device (enable USB debugging on the phone).

- [ ] **Step 2: Initialise git and root files**

```powershell
cd C:\Users\Ben\Documents\PCPhoneCam
git init
```

`pubspec.yaml`:
```yaml
name: pcphonecam_workspace
publish_to: none
environment:
  sdk: ^3.6.0
workspace:
  - packages/core
  - apps/phone_app
  - apps/pc_app
```

`.gitignore`:
```
.dart_tool/
build/
.flutter-plugins
.flutter-plugins-dependencies
*.iml
.idea/
local.properties
pubspec.lock
```

`LICENSE`: standard MIT text, `Copyright (c) 2026 Ben`.

`README.md`: title, one-paragraph description, "Status: under development".

- [ ] **Step 3: Create the three packages**

```powershell
flutter create --template=package packages/core --project-name pcphonecam_core
flutter create apps/phone_app --platforms=android --project-name phone_app --org dev.pcphonecam
flutter create apps/pc_app --platforms=windows,linux --project-name pc_app --org dev.pcphonecam
```

In each of the three generated `pubspec.yaml` files add `resolution: workspace` at top level and set `environment: sdk: ^3.6.0`. In both apps add:
```yaml
dependencies:
  pcphonecam_core:
    path: ../../packages/core
```
(With a workspace, `pcphonecam_core: any` also works; the path form is kept for clarity.)

- [ ] **Step 4: Add core dependencies**

```powershell
cd packages/core
flutter pub add crypto pointycastle async flutter_webrtc
cd ../..
flutter pub get
```
Expected: resolves without errors.

- [ ] **Step 5: Verify and commit**

Run: `cd packages/core; flutter test` → default template test passes (or "no tests"; delete the template test file if it references a removed symbol).

```bash
git add -A
git commit -m "chore: bootstrap Flutter workspace (core, phone_app, pc_app)"
```

---

### Task 1: Core models

**Files:**
- Create: `packages/core/lib/src/models.dart`, `packages/core/lib/pcphonecam_core.dart`
- Test: `packages/core/test/models_test.dart`

**Interfaces:**
- Produces:
  - `enum CameraFacing { front, back }`
  - `enum StreamOrientation { landscape, portrait, landscapeReverse, portraitReverse }` with `int get quarterTurns` (landscape 0, portrait 1, landscapeReverse 2, portraitReverse 3)
  - `class CameraMode { const CameraMode(int width, int height, int maxFps); toJson(); fromJson(Map) }`
  - `class StreamSettings { width, height, fps, CameraFacing camera, StreamOrientation orientation, bool audioEnabled; static const defaults; copyWith(...); toJson(); fromJson(Map) }`
  - `class CameraCapabilities { Map<CameraFacing, List<CameraMode>> modes; bool supports(CameraFacing, int w, int h, int fps); List<CameraMode> modesFor(CameraFacing); toJson(); fromJson(Map); factory fromPlatform(Map) }`

- [ ] **Step 1: Write the failing test**

`packages/core/test/models_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  test('StreamSettings JSON round trip', () {
    const s = StreamSettings(
      width: 3840,
      height: 2160,
      fps: 60,
      camera: CameraFacing.front,
      orientation: StreamOrientation.portraitReverse,
      audioEnabled: false,
    );
    expect(StreamSettings.fromJson(s.toJson()), s);
  });

  test('copyWith changes only given fields', () {
    final s = StreamSettings.defaults.copyWith(fps: 60);
    expect(s.fps, 60);
    expect(s.width, StreamSettings.defaults.width);
  });

  test('quarterTurns per orientation', () {
    expect(StreamOrientation.landscape.quarterTurns, 0);
    expect(StreamOrientation.portrait.quarterTurns, 1);
    expect(StreamOrientation.landscapeReverse.quarterTurns, 2);
    expect(StreamOrientation.portraitReverse.quarterTurns, 3);
  });

  test('CameraCapabilities.supports respects maxFps', () {
    final caps = CameraCapabilities({
      CameraFacing.back: [const CameraMode(3840, 2160, 60)],
    });
    expect(caps.supports(CameraFacing.back, 3840, 2160, 60), isTrue);
    expect(caps.supports(CameraFacing.back, 3840, 2160, 120), isFalse);
    expect(caps.supports(CameraFacing.front, 3840, 2160, 30), isFalse);
    expect(caps.supports(CameraFacing.back, 7680, 4320, 24), isFalse);
  });

  test('fromPlatform merges duplicate sizes keeping max fps', () {
    final caps = CameraCapabilities.fromPlatform({
      'back': [
        {'width': 1920, 'height': 1080, 'maxFps': 30},
        {'width': 1920, 'height': 1080, 'maxFps': 60},
        {'width': 1280, 'height': 720, 'maxFps': 30},
      ],
    });
    expect(caps.modesFor(CameraFacing.back).length, 2);
    expect(caps.supports(CameraFacing.back, 1920, 1080, 60), isTrue);
  });

  test('CameraCapabilities JSON round trip', () {
    final caps = CameraCapabilities({
      CameraFacing.front: [const CameraMode(1280, 720, 30)],
      CameraFacing.back: [const CameraMode(1920, 1080, 60)],
    });
    final back = CameraCapabilities.fromJson(caps.toJson());
    expect(back.supports(CameraFacing.front, 1280, 720, 30), isTrue);
    expect(back.supports(CameraFacing.back, 1920, 1080, 60), isTrue);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd packages/core; flutter test test/models_test.dart`
Expected: FAIL (`pcphonecam_core.dart` / symbols not found).

- [ ] **Step 3: Write minimal implementation**

`packages/core/lib/src/models.dart`:
```dart
enum CameraFacing { front, back }

enum StreamOrientation {
  landscape,
  portrait,
  landscapeReverse,
  portraitReverse;

  /// Clockwise quarter turns applied by the viewer to the sensor-native
  /// (landscape) image.
  int get quarterTurns => switch (this) {
        StreamOrientation.landscape => 0,
        StreamOrientation.portrait => 1,
        StreamOrientation.landscapeReverse => 2,
        StreamOrientation.portraitReverse => 3,
      };
}

class CameraMode {
  const CameraMode(this.width, this.height, this.maxFps);

  final int width;
  final int height;
  final int maxFps;

  Map<String, Object?> toJson() =>
      {'width': width, 'height': height, 'maxFps': maxFps};

  factory CameraMode.fromJson(Map<String, Object?> j) => CameraMode(
        j['width']! as int,
        j['height']! as int,
        j['maxFps']! as int,
      );

  @override
  bool operator ==(Object other) =>
      other is CameraMode &&
      other.width == width &&
      other.height == height &&
      other.maxFps == maxFps;

  @override
  int get hashCode => Object.hash(width, height, maxFps);
}

class StreamSettings {
  const StreamSettings({
    required this.width,
    required this.height,
    required this.fps,
    required this.camera,
    required this.orientation,
    required this.audioEnabled,
  });

  static const defaults = StreamSettings(
    width: 1920,
    height: 1080,
    fps: 30,
    camera: CameraFacing.back,
    orientation: StreamOrientation.landscape,
    audioEnabled: true,
  );

  final int width;
  final int height;
  final int fps;
  final CameraFacing camera;
  final StreamOrientation orientation;
  final bool audioEnabled;

  StreamSettings copyWith({
    int? width,
    int? height,
    int? fps,
    CameraFacing? camera,
    StreamOrientation? orientation,
    bool? audioEnabled,
  }) =>
      StreamSettings(
        width: width ?? this.width,
        height: height ?? this.height,
        fps: fps ?? this.fps,
        camera: camera ?? this.camera,
        orientation: orientation ?? this.orientation,
        audioEnabled: audioEnabled ?? this.audioEnabled,
      );

  Map<String, Object?> toJson() => {
        'width': width,
        'height': height,
        'fps': fps,
        'camera': camera.name,
        'orientation': orientation.name,
        'audioEnabled': audioEnabled,
      };

  factory StreamSettings.fromJson(Map<String, Object?> j) => StreamSettings(
        width: j['width']! as int,
        height: j['height']! as int,
        fps: j['fps']! as int,
        camera: CameraFacing.values.byName(j['camera']! as String),
        orientation:
            StreamOrientation.values.byName(j['orientation']! as String),
        audioEnabled: j['audioEnabled']! as bool,
      );

  @override
  bool operator ==(Object other) =>
      other is StreamSettings &&
      other.width == width &&
      other.height == height &&
      other.fps == fps &&
      other.camera == camera &&
      other.orientation == orientation &&
      other.audioEnabled == audioEnabled;

  @override
  int get hashCode =>
      Object.hash(width, height, fps, camera, orientation, audioEnabled);
}

class CameraCapabilities {
  CameraCapabilities(this.modes);

  final Map<CameraFacing, List<CameraMode>> modes;

  List<CameraMode> modesFor(CameraFacing f) => modes[f] ?? const [];

  bool supports(CameraFacing f, int width, int height, int fps) =>
      modesFor(f).any((m) =>
          m.width == width && m.height == height && fps > 0 && fps <= m.maxFps);

  Map<String, Object?> toJson() => {
        for (final e in modes.entries)
          e.key.name: [for (final m in e.value) m.toJson()],
      };

  factory CameraCapabilities.fromJson(Map<String, Object?> j) =>
      CameraCapabilities({
        for (final f in CameraFacing.values)
          if (j[f.name] != null)
            f: [
              for (final m in j[f.name]! as List)
                CameraMode.fromJson((m as Map).cast<String, Object?>()),
            ],
      });

  /// Builds capabilities from the Android platform channel payload and merges
  /// duplicate sizes (multiple physical cameras) keeping the highest fps.
  factory CameraCapabilities.fromPlatform(Map<Object?, Object?> raw) {
    final out = <CameraFacing, List<CameraMode>>{};
    for (final f in CameraFacing.values) {
      final list = raw[f.name];
      if (list == null) continue;
      final best = <(int, int), int>{};
      for (final m in list as List) {
        final mm = (m as Map).cast<String, Object?>();
        final key = (mm['width']! as int, mm['height']! as int);
        final fps = mm['maxFps']! as int;
        if (fps > (best[key] ?? 0)) best[key] = fps;
      }
      out[f] = [
        for (final e in best.entries) CameraMode(e.key.$1, e.key.$2, e.value),
      ]..sort((a, b) => (b.width * b.height).compareTo(a.width * a.height));
    }
    return CameraCapabilities(out);
  }
}
```

`packages/core/lib/pcphonecam_core.dart`:
```dart
export 'src/models.dart';
```

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/models_test.dart` → PASS

- [ ] **Step 5: Commit**

```bash
git add packages/core
git commit -m "feat(core): stream settings and camera capability models"
```

---

### Task 2: Message codec

**Files:**
- Create: `packages/core/lib/src/messages.dart`
- Modify: `packages/core/lib/pcphonecam_core.dart`
- Test: `packages/core/test/messages_test.dart`

**Interfaces:**
- Consumes: `StreamSettings`, `CameraCapabilities` (Task 1).
- Produces: `sealed class Message`; subclasses and fields:
  - `AuthA(String credentialId, String a)` — client→server, hex `A`
  - `AuthB(String salt, String b)` — server→client
  - `AuthM1(String m1)`, `AuthM2(String m2)`
  - `AuthFail(String reason, {int? retryAfterSeconds})` — reasons: `bad_credentials`, `locked_out`, `busy`, `protocol`
  - `Offer(String sdp, String mac)`, `Answer(String sdp, String mac)`
  - `SettingsRequest(StreamSettings settings)`
  - `SettingsState(StreamSettings effective, CameraCapabilities capabilities)`
  - `SettingsRejected(String reason)`
  - `RememberRequest()`, `TrustedGrant(String id, String secret)`
  - `Bye()`
  - `String encodeMessage(Message m)`, `Message decodeMessage(String s)` (throws `FormatException`), `const int maxMessageBytes = 65536`.

- [ ] **Step 1: Write the failing test**

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  final caps = CameraCapabilities({
    CameraFacing.back: [const CameraMode(1920, 1080, 60)],
  });

  final samples = <Message>[
    const AuthA('pin', 'ab12'),
    const AuthB('cd34', 'ef56'),
    const AuthM1('aa'),
    const AuthM2('bb'),
    const AuthFail('locked_out', retryAfterSeconds: 42),
    const AuthFail('bad_credentials'),
    const Offer('v=0...', 'mac1'),
    const Answer('v=0...', 'mac2'),
    SettingsRequest(StreamSettings.defaults),
    SettingsState(StreamSettings.defaults, caps),
    const SettingsRejected('unsupported_mode'),
    const RememberRequest(),
    const TrustedGrant('id1', 'secret1'),
    const Bye(),
  ];

  for (final m in samples) {
    test('round trip ${m.runtimeType}', () {
      final decoded = decodeMessage(encodeMessage(m));
      expect(decoded.runtimeType, m.runtimeType);
      expect(encodeMessage(decoded), encodeMessage(m));
    });
  }

  test('unknown type throws FormatException', () {
    expect(() => decodeMessage('{"t":"nope"}'), throwsFormatException);
  });

  test('non-object JSON throws FormatException', () {
    expect(() => decodeMessage('[1,2]'), throwsFormatException);
    expect(() => decodeMessage('not json'), throwsFormatException);
  });

  test('missing fields throw FormatException', () {
    expect(() => decodeMessage('{"t":"auth_a"}'), throwsFormatException);
  });

  test('oversized payload throws FormatException', () {
    final big = '{"t":"offer","sdp":"${'x' * (maxMessageBytes + 1)}","mac":""}';
    expect(() => decodeMessage(big), throwsFormatException);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/messages_test.dart` → FAIL (symbols not defined).

- [ ] **Step 3: Write minimal implementation**

`packages/core/lib/src/messages.dart`:
```dart
import 'dart:convert';

import 'models.dart';

const int maxMessageBytes = 65536;

sealed class Message {
  const Message();
  String get type;
  Map<String, Object?> body() => const {};
}

class AuthA extends Message {
  const AuthA(this.credentialId, this.a);
  final String credentialId;
  final String a;
  @override
  String get type => 'auth_a';
  @override
  Map<String, Object?> body() => {'credentialId': credentialId, 'a': a};
}

class AuthB extends Message {
  const AuthB(this.salt, this.b);
  final String salt;
  final String b;
  @override
  String get type => 'auth_b';
  @override
  Map<String, Object?> body() => {'salt': salt, 'b': b};
}

class AuthM1 extends Message {
  const AuthM1(this.m1);
  final String m1;
  @override
  String get type => 'auth_m1';
  @override
  Map<String, Object?> body() => {'m1': m1};
}

class AuthM2 extends Message {
  const AuthM2(this.m2);
  final String m2;
  @override
  String get type => 'auth_m2';
  @override
  Map<String, Object?> body() => {'m2': m2};
}

class AuthFail extends Message {
  const AuthFail(this.reason, {this.retryAfterSeconds});
  final String reason;
  final int? retryAfterSeconds;
  @override
  String get type => 'auth_fail';
  @override
  Map<String, Object?> body() => {
        'reason': reason,
        if (retryAfterSeconds != null) 'retryAfterSeconds': retryAfterSeconds,
      };
}

class Offer extends Message {
  const Offer(this.sdp, this.mac);
  final String sdp;
  final String mac;
  @override
  String get type => 'offer';
  @override
  Map<String, Object?> body() => {'sdp': sdp, 'mac': mac};
}

class Answer extends Message {
  const Answer(this.sdp, this.mac);
  final String sdp;
  final String mac;
  @override
  String get type => 'answer';
  @override
  Map<String, Object?> body() => {'sdp': sdp, 'mac': mac};
}

class SettingsRequest extends Message {
  const SettingsRequest(this.settings);
  final StreamSettings settings;
  @override
  String get type => 'settings_request';
  @override
  Map<String, Object?> body() => {'settings': settings.toJson()};
}

class SettingsState extends Message {
  const SettingsState(this.effective, this.capabilities);
  final StreamSettings effective;
  final CameraCapabilities capabilities;
  @override
  String get type => 'settings_state';
  @override
  Map<String, Object?> body() => {
        'effective': effective.toJson(),
        'capabilities': capabilities.toJson(),
      };
}

class SettingsRejected extends Message {
  const SettingsRejected(this.reason);
  final String reason;
  @override
  String get type => 'settings_rejected';
  @override
  Map<String, Object?> body() => {'reason': reason};
}

class RememberRequest extends Message {
  const RememberRequest();
  @override
  String get type => 'remember_request';
}

class TrustedGrant extends Message {
  const TrustedGrant(this.id, this.secret);
  final String id;
  final String secret;
  @override
  String get type => 'trusted_grant';
  @override
  Map<String, Object?> body() => {'id': id, 'secret': secret};
}

class Bye extends Message {
  const Bye();
  @override
  String get type => 'bye';
}

String encodeMessage(Message m) => jsonEncode({'t': m.type, ...m.body()});

Message decodeMessage(String s) {
  if (s.length > maxMessageBytes) {
    throw const FormatException('message too large');
  }
  final Object? raw;
  try {
    raw = jsonDecode(s);
  } on FormatException {
    rethrow;
  }
  if (raw is! Map) throw const FormatException('message is not an object');
  final j = raw.cast<String, Object?>();
  try {
    return switch (j['t']) {
      'auth_a' => AuthA(j['credentialId']! as String, j['a']! as String),
      'auth_b' => AuthB(j['salt']! as String, j['b']! as String),
      'auth_m1' => AuthM1(j['m1']! as String),
      'auth_m2' => AuthM2(j['m2']! as String),
      'auth_fail' => AuthFail(
          j['reason']! as String,
          retryAfterSeconds: j['retryAfterSeconds'] as int?,
        ),
      'offer' => Offer(j['sdp']! as String, j['mac']! as String),
      'answer' => Answer(j['sdp']! as String, j['mac']! as String),
      'settings_request' => SettingsRequest(StreamSettings.fromJson(
          (j['settings']! as Map).cast<String, Object?>())),
      'settings_state' => SettingsState(
          StreamSettings.fromJson(
              (j['effective']! as Map).cast<String, Object?>()),
          CameraCapabilities.fromJson(
              (j['capabilities']! as Map).cast<String, Object?>()),
        ),
      'settings_rejected' => SettingsRejected(j['reason']! as String),
      'remember_request' => const RememberRequest(),
      'trusted_grant' =>
        TrustedGrant(j['id']! as String, j['secret']! as String),
      'bye' => const Bye(),
      _ => throw FormatException('unknown message type: ${j['t']}'),
    };
  } on FormatException {
    rethrow;
  } on TypeError {
    throw const FormatException('malformed message');
  } on ArgumentError {
    throw const FormatException('malformed message');
  }
}
```
Note: `j['x']!` on a missing key throws `TypeError` (null check); `byName` throws `ArgumentError`. Both are mapped to `FormatException`.

Add to `pcphonecam_core.dart`: `export 'src/messages.dart';`

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/messages_test.dart` → PASS

- [ ] **Step 5: Commit**

```bash
git add packages/core
git commit -m "feat(core): signaling and control message codec"
```

---

### Task 3: SRP-6a handshake primitives and message MAC

**Files:**
- Create: `packages/core/lib/src/crypto/srp.dart`
- Modify: `packages/core/lib/pcphonecam_core.dart`
- Test: `packages/core/test/srp_test.dart`

**Why SRP:** a PIN has ~20 bits of entropy; a plain HMAC proof would let an eavesdropper brute-force it offline. SRP-6a is a PAKE: a passive or active attacker gets one guess per connection attempt, which the lockout bounds.

**Interfaces:**
- Produces:
  - `class SrpVerifier { final Uint8List salt; final BigInt verifier; }`
  - `SrpVerifier createSrpVerifier(String secret, {Random? random})`
  - `class SrpException implements Exception`
  - `class SrpServerSession { SrpServerSession(SrpVerifier v, {Random? random}); BigInt get B; void receiveA(BigInt a) /* throws SrpException */; bool verifyM1(BigInt m1); BigInt get m2; Uint8List get sessionKey; }`
  - `class SrpClientSession { SrpClientSession(String secret, {Random? random}); BigInt get A; void receiveB(Uint8List salt, BigInt b) /* throws SrpException */; BigInt get m1; bool verifyM2(BigInt m2); Uint8List get sessionKey; }`
  - `String toHex(BigInt)`, `BigInt fromHex(String)`, `String bytesToHex(List<int>)`, `Uint8List hexToBytes(String)`
  - `String messageMac(Uint8List key, String label, String payload)` (HMAC-SHA256 hex), `bool macEquals(String a, String b)` (constant time)

- [ ] **Step 1: Write the failing test**

```dart
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  (SrpClientSession, SrpServerSession) exchange(String clientPin, String serverPin) {
    final verifier = createSrpVerifier(serverPin);
    final server = SrpServerSession(verifier);
    final client = SrpClientSession(clientPin);
    server.receiveA(client.A);
    client.receiveB(verifier.salt, server.B);
    return (client, server);
  }

  test('matching PIN: evidence verifies both ways, keys equal', () {
    final (client, server) = exchange('123456', '123456');
    expect(server.verifyM1(client.m1), isTrue);
    expect(client.verifyM2(server.m2), isTrue);
    expect(client.sessionKey, server.sessionKey);
    expect(client.sessionKey.length, 32);
  });

  test('wrong PIN: server rejects M1', () {
    final (client, server) = exchange('000000', '123456');
    expect(server.verifyM1(client.m1), isFalse);
  });

  test('sessions use fresh keys', () {
    final (c1, s1) = exchange('123456', '123456');
    final (c2, s2) = exchange('123456', '123456');
    s1.verifyM1(c1.m1);
    s2.verifyM1(c2.m1);
    expect(c1.sessionKey, isNot(c2.sessionKey));
  });

  test('A == 0 mod N is rejected', () {
    final server = SrpServerSession(createSrpVerifier('123456'));
    expect(() => server.receiveA(BigInt.zero), throwsA(isA<SrpException>()));
  });

  test('B == 0 mod N is rejected', () {
    final client = SrpClientSession('123456');
    expect(() => client.receiveB(Uint8List(16), BigInt.zero),
        throwsA(isA<SrpException>()));
  });

  test('hex helpers round trip', () {
    final v = BigInt.parse('deadbeef', radix: 16);
    expect(fromHex(toHex(v)), v);
    expect(hexToBytes(bytesToHex([1, 2, 255])), [1, 2, 255]);
  });

  test('messageMac depends on key, label and payload', () {
    final k1 = Uint8List.fromList(List.filled(32, 1));
    final k2 = Uint8List.fromList(List.filled(32, 2));
    final a = messageMac(k1, 'offer', 'sdp');
    expect(macEquals(a, messageMac(k1, 'offer', 'sdp')), isTrue);
    expect(macEquals(a, messageMac(k2, 'offer', 'sdp')), isFalse);
    expect(macEquals(a, messageMac(k1, 'answer', 'sdp')), isFalse);
    expect(macEquals(a, messageMac(k1, 'offer', 'sdp2')), isFalse);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/srp_test.dart` → FAIL (symbols not defined).

- [ ] **Step 3: Write minimal implementation**

First confirm the group constants import. In `packages/core`, run:
```powershell
flutter pub deps | Select-String pointycastle
```
and open the installed `pointycastle` package's `lib/srp/srp6_standard_groups.dart` (path printed by `flutter pub deps --style=compact` / `.dart_tool/package_config.json`). Confirm it exposes `SRP6StandardGroups.rfc5054_2048` with `N` and `g`. The only lines that depend on this are the two constants below; if the names differ, adjust only those two lines.

`packages/core/lib/src/crypto/srp.dart`:
```dart
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart' show SRP6StandardGroups;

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
```
Notes: payload strings (SDP) are ASCII; `codeUnits` is fine. `toHex`/`fromHex` assume non-negative values.

Add to `pcphonecam_core.dart`: `export 'src/crypto/srp.dart';`

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/srp_test.dart` → PASS
Also run a one-off sanity check in the test file or REPL that `_n.bitLength == 2048`; add as an extra test:
```dart
test('group is 2048-bit', () {
  final v = createSrpVerifier('x');
  expect(v.verifier.bitLength, lessThanOrEqualTo(2048));
});
```

- [ ] **Step 5: Commit**

```bash
git add packages/core
git commit -m "feat(core): SRP-6a PIN handshake primitives and message MAC"
```

---

### Task 4: PIN service (PIN, lockout, rotation) and trusted store

**Files:**
- Create: `packages/core/lib/src/auth/pin_service.dart`, `packages/core/lib/src/auth/trusted_store.dart`
- Modify: `packages/core/lib/pcphonecam_core.dart`
- Test: `packages/core/test/pin_service_test.dart`, `packages/core/test/trusted_store_test.dart`

**Interfaces:**
- Consumes: `SrpVerifier`, `createSrpVerifier` (Task 3).
- Produces:
  - `abstract interface class AttemptGuard { bool get isLockedOut; int? get retryAfterSeconds; void recordFailure(); void recordSuccess(); }`
  - `class PinService implements AttemptGuard { PinService({Random? random, DateTime Function()? now, int maxAttempts = 5, Duration lockout = const Duration(seconds: 60), int digits = 6}); String get pin; SrpVerifier get verifier; void rotate(); Stream<void> get changes; }`
  - `abstract interface class KeyValueStore { String? read(String key); Future<void> write(String key, String value); }` and `MemoryKeyValueStore`
  - `class TrustedEntry { String id; String label; SrpVerifier verifier; }` — persisted as JSON
  - `class TrustedStore { TrustedStore(KeyValueStore store); List<TrustedEntry> get entries; SrpVerifier? lookup(String id); Future<({String id, String secret})> add(String label); Future<void> remove(String id); }`

- [ ] **Step 1: Write the failing tests**

`pin_service_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  test('PIN has the configured digits', () {
    final s = PinService();
    expect(s.pin, matches(RegExp(r'^\d{6}$')));
  });

  test('lockout after maxAttempts and PIN rotates', () {
    var now = DateTime(2026, 1, 1);
    final s = PinService(now: () => now, maxAttempts: 3);
    final old = s.pin;
    s.recordFailure();
    s.recordFailure();
    expect(s.isLockedOut, isFalse);
    s.recordFailure();
    expect(s.isLockedOut, isTrue);
    expect(s.retryAfterSeconds, 60);
    expect(s.pin, isNot(old)); // rotated (6-digit collision odds ~1e-6)
  });

  test('lockout expires', () {
    var now = DateTime(2026, 1, 1);
    final s = PinService(now: () => now, maxAttempts: 1);
    s.recordFailure();
    expect(s.isLockedOut, isTrue);
    now = now.add(const Duration(seconds: 61));
    expect(s.isLockedOut, isFalse);
    expect(s.retryAfterSeconds, isNull);
  });

  test('success resets failure counter', () {
    final s = PinService(maxAttempts: 3);
    s.recordFailure();
    s.recordFailure();
    s.recordSuccess();
    s.recordFailure();
    s.recordFailure();
    expect(s.isLockedOut, isFalse);
  });

  test('verifier matches the PIN', () {
    final s = PinService();
    final client = SrpClientSession(s.pin);
    final server = SrpServerSession(s.verifier);
    server.receiveA(client.A);
    client.receiveB(s.verifier.salt, server.B);
    expect(server.verifyM1(client.m1), isTrue);
  });

  test('rotate changes verifier and notifies', () async {
    final s = PinService();
    final before = s.verifier;
    final fut = s.changes.first;
    s.rotate();
    await fut;
    expect(s.verifier.salt, isNot(before.salt));
  });
}
```

`trusted_store_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  test('add, lookup, persist and remove', () async {
    final kv = MemoryKeyValueStore();
    final store = TrustedStore(kv);
    final g = await store.add('Ben-PC');
    expect(store.lookup(g.id), isNotNull);
    expect(store.entries.single.label, 'Ben-PC');

    // A new store over the same backing data sees the entry.
    final again = TrustedStore(kv);
    expect(again.lookup(g.id), isNotNull);

    // The secret authenticates against the stored verifier.
    final v = again.lookup(g.id)!;
    final c = SrpClientSession(g.secret);
    final s = SrpServerSession(v);
    s.receiveA(c.A);
    c.receiveB(v.salt, s.B);
    expect(s.verifyM1(c.m1), isTrue);

    await again.remove(g.id);
    expect(again.lookup(g.id), isNull);
  });

  test('unknown id returns null', () {
    expect(TrustedStore(MemoryKeyValueStore()).lookup('nope'), isNull);
  });
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/pin_service_test.dart test/trusted_store_test.dart` → FAIL.

- [ ] **Step 3: Write minimal implementation**

`packages/core/lib/src/auth/pin_service.dart`:
```dart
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
    this.digits = 6,
  })  : _random = random ?? Random.secure(),
        _now = now ?? DateTime.now {
    rotate();
  }

  final Random _random;
  final DateTime Function() _now;
  final int maxAttempts;
  final Duration lockout;
  final int digits;

  late String _pin;
  late SrpVerifier _verifier;
  int _failures = 0;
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
      _lockedUntil = _now().add(lockout);
      rotate();
    }
  }

  @override
  void recordSuccess() => _failures = 0;
}
```
Note: `retryAfterSeconds` right after lockout is `lockout.inSeconds` (60) because `difference` is exact with the injected clock.

`packages/core/lib/src/auth/trusted_store.dart`:
```dart
import 'dart:convert';
import 'dart:math';

import '../crypto/srp.dart';

abstract interface class KeyValueStore {
  String? read(String key);
  Future<void> write(String key, String value);
}

class MemoryKeyValueStore implements KeyValueStore {
  final _map = <String, String>{};
  @override
  String? read(String key) => _map[key];
  @override
  Future<void> write(String key, String value) async => _map[key] = value;
}

class TrustedEntry {
  TrustedEntry(this.id, this.label, this.verifier);
  final String id;
  final String label;
  final SrpVerifier verifier;

  Map<String, Object?> toJson() => {
        'id': id,
        'label': label,
        'salt': bytesToHex(verifier.salt),
        'v': toHex(verifier.verifier),
      };

  factory TrustedEntry.fromJson(Map<String, Object?> j) => TrustedEntry(
        j['id']! as String,
        j['label']! as String,
        SrpVerifier(hexToBytes(j['salt']! as String), fromHex(j['v']! as String)),
      );
}

class TrustedStore {
  TrustedStore(this._kv) {
    final raw = _kv.read(_key);
    if (raw != null) {
      for (final e in jsonDecode(raw) as List) {
        final entry = TrustedEntry.fromJson((e as Map).cast<String, Object?>());
        _entries[entry.id] = entry;
      }
    }
  }

  static const _key = 'trusted_entries';
  final KeyValueStore _kv;
  final _entries = <String, TrustedEntry>{};

  List<TrustedEntry> get entries => List.unmodifiable(_entries.values);

  SrpVerifier? lookup(String id) => _entries[id]?.verifier;

  Future<({String id, String secret})> add(String label) async {
    final r = Random.secure();
    String rnd(int n) => bytesToHex(List.generate(n, (_) => r.nextInt(256)));
    final id = rnd(8);
    final secret = rnd(32);
    _entries[id] = TrustedEntry(id, label, createSrpVerifier(secret));
    await _persist();
    return (id: id, secret: secret);
  }

  Future<void> remove(String id) async {
    _entries.remove(id);
    await _persist();
  }

  Future<void> _persist() => _kv.write(
      _key, jsonEncode([for (final e in _entries.values) e.toJson()]));
}
```

Add exports for both files to `pcphonecam_core.dart`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/pin_service_test.dart test/trusted_store_test.dart` → PASS

- [ ] **Step 5: Commit**

```bash
git add packages/core
git commit -m "feat(core): PIN service with lockout/rotation and trusted PC store"
```

---

### Task 5: Message channel and authenticated handshake

**Files:**
- Create: `packages/core/lib/src/signaling/channel.dart`, `packages/core/lib/src/signaling/handshake.dart`, `packages/core/lib/testing.dart`
- Modify: `packages/core/lib/pcphonecam_core.dart`
- Test: `packages/core/test/handshake_test.dart`

**Interfaces:**
- Consumes: messages (Task 2), SRP (Task 3), `AttemptGuard`/`PinService` (Task 4).
- Produces:
  - `abstract interface class MessageChannel { void send(Message m); Future<Message> receive({Duration timeout = const Duration(seconds: 15)}); Future<void> close(); }`
  - `class ProtocolException implements Exception { String message; }`
  - `class MemoryChannel implements MessageChannel { static (MemoryChannel, MemoryChannel) pair(); }`
  - `typedef CredentialLookup = SrpVerifier? Function(String credentialId);`
  - `class ServerAuthResult { Uint8List sessionKey; String credentialId; }`
  - `class AuthException implements Exception { String reason; int? retryAfterSeconds; }`
  - `Future<ServerAuthResult> runServerHandshake(MessageChannel ch, {required CredentialLookup lookup, required AttemptGuard guard})`
  - `Future<Uint8List> runClientHandshake(MessageChannel ch, {required String credentialId, required String secret})`
  - Credential id `'pin'` is reserved for the current PIN (`const pinCredentialId = 'pin'`).

- [ ] **Step 1: Write the failing test**

```dart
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
    final server = runServerHandshake(a, lookup: lookup, guard: pin);
    ServerAuthResult? sr;
    Object? err;
    Uint8List? key;
    try {
      key = await runClientHandshake(b, credentialId: id, secret: secret);
    } catch (e) {
      err = e;
    }
    try {
      sr = await server;
    } catch (_) {}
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
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/handshake_test.dart` → FAIL.

- [ ] **Step 3: Write minimal implementation**

`packages/core/lib/src/signaling/channel.dart`:
```dart
import 'dart:async';
import 'dart:io';

import 'package:async/async.dart';

import '../messages.dart';

class ProtocolException implements Exception {
  ProtocolException(this.message);
  final String message;
  @override
  String toString() => 'ProtocolException: $message';
}

abstract interface class MessageChannel {
  void send(Message m);
  Future<Message> receive({Duration timeout = const Duration(seconds: 15)});
  Future<void> close();
}

/// In-memory channel pair for tests.
class MemoryChannel implements MessageChannel {
  MemoryChannel._(this._in);

  final StreamController<Message> _in;
  late final MemoryChannel _peer;
  late final StreamQueue<Message> _queue = StreamQueue(_in.stream);

  static (MemoryChannel, MemoryChannel) pair() {
    final a = MemoryChannel._(StreamController<Message>());
    final b = MemoryChannel._(StreamController<Message>());
    a._peer = b;
    b._peer = a;
    return (a, b);
  }

  @override
  void send(Message m) {
    if (!_peer._in.isClosed) _peer._in.add(m);
  }

  @override
  Future<Message> receive(
      {Duration timeout = const Duration(seconds: 15)}) async {
    try {
      return await _queue.next.timeout(timeout);
    } on StateError {
      throw ProtocolException('channel closed');
    } on TimeoutException {
      throw ProtocolException('timeout');
    }
  }

  @override
  Future<void> close() async {
    await _in.close();
    await _peer._in.close();
  }
}

class WebSocketMessageChannel implements MessageChannel {
  WebSocketMessageChannel(this._ws) : _queue = StreamQueue(_ws);

  final WebSocket _ws;
  final StreamQueue<dynamic> _queue;

  @override
  void send(Message m) => _ws.add(encodeMessage(m));

  @override
  Future<Message> receive(
      {Duration timeout = const Duration(seconds: 15)}) async {
    final Object? raw;
    try {
      raw = await _queue.next.timeout(timeout);
    } on StateError {
      throw ProtocolException('channel closed');
    } on TimeoutException {
      throw ProtocolException('timeout');
    }
    if (raw is! String) throw ProtocolException('binary frame');
    try {
      return decodeMessage(raw);
    } on FormatException catch (e) {
      throw ProtocolException(e.message);
    }
  }

  @override
  Future<void> close() => _ws.close();
}
```

`packages/core/lib/src/signaling/handshake.dart`:
```dart
import 'dart:typed_data';

import '../auth/pin_service.dart';
import '../crypto/srp.dart';
import '../messages.dart';
import 'channel.dart';

const String pinCredentialId = 'pin';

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

// Used for unknown credential ids so the response is indistinguishable from
// a wrong secret.
final SrpVerifier _dummy = createSrpVerifier('unknown-credential-dummy');

Future<ServerAuthResult> runServerHandshake(
  MessageChannel ch, {
  required CredentialLookup lookup,
  required AttemptGuard guard,
}) async {
  final first = await ch.receive();
  if (first is! AuthA) {
    ch.send(const AuthFail('protocol'));
    throw AuthException('protocol');
  }
  if (guard.isLockedOut) {
    ch.send(AuthFail('locked_out', retryAfterSeconds: guard.retryAfterSeconds));
    throw AuthException('locked_out', retryAfterSeconds: guard.retryAfterSeconds);
  }

  final verifier = lookup(first.credentialId) ?? _dummy;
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

  final m1 = await ch.receive();
  if (m1 is! AuthM1) {
    ch.send(const AuthFail('protocol'));
    throw AuthException('protocol');
  }
  final ok = session.verifyM1(fromHex(m1.m1));
  final known = lookup(first.credentialId) != null;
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
  guard.recordSuccess();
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
  }
  ch.send(AuthM1(toHex(session.m1)));

  final m2 = await ch.receive();
  if (m2 is AuthFail) {
    throw AuthException(m2.reason, retryAfterSeconds: m2.retryAfterSeconds);
  }
  if (m2 is! AuthM2 || !session.verifyM2(fromHex(m2.m2))) {
    throw AuthException('protocol');
  }
  return session.sessionKey;
}
```

`packages/core/lib/testing.dart`:
```dart
export 'src/signaling/channel.dart' show MemoryChannel;
```

Add to `pcphonecam_core.dart`: `export 'src/signaling/channel.dart' hide MemoryChannel;` and `export 'src/signaling/handshake.dart';`

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/handshake_test.dart` → PASS

- [ ] **Step 5: Commit**

```bash
git add packages/core
git commit -m "feat(core): message channel and PIN-authenticated handshake"
```

---

### Task 6: Signaling WebSocket server

**Files:**
- Create: `packages/core/lib/src/signaling/server.dart`
- Modify: `packages/core/lib/pcphonecam_core.dart`
- Test: `packages/core/test/server_test.dart`

**Interfaces:**
- Consumes: `MessageChannel`, `WebSocketMessageChannel` (Task 5).
- Produces: `class SignalingServer { SignalingServer({required void Function(MessageChannel) onChannel}); Future<int> start({int port = 0}); Future<void> stop(); }`

- [ ] **Step 1: Write the failing test**

```dart
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  test('delivers a decoded message from a client', () async {
    final received = Completer<Message>();
    final server = SignalingServer(onChannel: (ch) async {
      received.complete(await ch.receive());
    });
    final port = await server.start();
    final ws = await WebSocket.connect('ws://127.0.0.1:$port');
    ws.add(encodeMessage(const Bye()));
    expect(await received.future, isA<Bye>());
    await ws.close();
    await server.stop();
  });

  test('garbage frame yields ProtocolException; server keeps serving '
      '(review focus 4)', () async {
    final errors = <Object>[];
    final good = Completer<Message>();
    var n = 0;
    final server = SignalingServer(onChannel: (ch) async {
      n++;
      try {
        final m = await ch.receive();
        if (!good.isCompleted) good.complete(m);
      } catch (e) {
        errors.add(e);
        await ch.close();
      }
    });
    final port = await server.start();

    final bad = await WebSocket.connect('ws://127.0.0.1:$port');
    bad.add('{{{not json');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(errors.single, isA<ProtocolException>());

    final ok = await WebSocket.connect('ws://127.0.0.1:$port');
    ok.add(encodeMessage(const Bye()));
    expect(await good.future, isA<Bye>());
    expect(n, 2);
    await bad.close();
    await ok.close();
    await server.stop();
  });

  test('oversized frame is rejected', () async {
    final errors = <Object>[];
    final server = SignalingServer(onChannel: (ch) async {
      try {
        await ch.receive();
      } catch (e) {
        errors.add(e);
      }
    });
    final port = await server.start();
    final ws = await WebSocket.connect('ws://127.0.0.1:$port');
    ws.add('x' * (maxMessageBytes + 10));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(errors.single, isA<ProtocolException>());
    await ws.close();
    await server.stop();
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/server_test.dart` → FAIL.

- [ ] **Step 3: Write minimal implementation**

`packages/core/lib/src/signaling/server.dart`:
```dart
import 'dart:async';
import 'dart:io';

import 'channel.dart';

class SignalingServer {
  SignalingServer({required this.onChannel});

  final void Function(MessageChannel channel) onChannel;
  HttpServer? _http;

  /// Starts listening on all IPv4 interfaces. Returns the bound port.
  Future<int> start({int port = 0}) async {
    final http = await HttpServer.bind(InternetAddress.anyIPv4, port);
    _http = http;
    http.listen((req) async {
      if (!WebSocketTransformer.isUpgradeRequest(req)) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }
      try {
        final ws = await WebSocketTransformer.upgrade(req);
        // Receive-buffer is bounded by decodeMessage's size check; also close
        // idle sockets that never speak.
        ws.pingInterval = const Duration(seconds: 10);
        onChannel(WebSocketMessageChannel(ws));
      } catch (_) {
        // A failed upgrade must not take the server down.
      }
    }, onError: (_) {});
    return http.port;
  }

  Future<void> stop() async {
    await _http?.close(force: true);
    _http = null;
  }
}
```
Oversized frames: `WebSocketMessageChannel.receive` calls `decodeMessage`, which throws `FormatException('message too large')` for strings over `maxMessageBytes`, mapped to `ProtocolException`.

Add export `src/signaling/server.dart`.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/server_test.dart` → PASS

- [ ] **Step 5: Commit**

```bash
git add packages/core
git commit -m "feat(core): signaling WebSocket server"
```

---

### Task 7: Transport interfaces, bitrate, backoff, discovery constants

**Files:**
- Create: `packages/core/lib/src/transport.dart`, `packages/core/lib/src/bitrate.dart`, `packages/core/lib/src/backoff.dart`, `packages/core/lib/src/discovery.dart`
- Modify: `packages/core/lib/pcphonecam_core.dart`, `packages/core/lib/testing.dart`
- Test: `packages/core/test/bitrate_test.dart`, `packages/core/test/backoff_test.dart`

**Interfaces:**
- Consumes: models (Task 1).
- Produces:
  - `enum TransportState { idle, connecting, authenticating, connected, reconnecting, failed, closed }`
  - `abstract interface class Transport { Stream<TransportState> get state; TransportState get currentState; Future<void> dispose(); }`
  - `abstract interface class SenderTransport implements Transport { Future<int> start(); Future<void> applySettings(StreamSettings s); StreamSettings get settings; Stream<StreamSettings> get settingsChanges; Future<void> stop(); }` — `start()` returns the signaling port.
  - `abstract interface class ReceiverTransport implements Transport { Future<void> connect(PhoneEndpoint endpoint, {required String credentialId, required String secret, bool remember = false}); Future<void> disconnect(); Future<void> requestSettings(StreamSettings s); StreamSettings? get effectiveSettings; CameraCapabilities? get capabilities; Stream<void> get settingsChanges; Stream<String> get rejections; Stream<({String id, String secret})> get trustedGrants; String? get lastAuthFailure; Widget buildVideoView({required int quarterTurns}); }`
  - `class PhoneEndpoint { String name; String deviceId; String host; int port; }`
  - `const String serviceType = '_pcphonecam._tcp'`
  - `int targetBitrateBps(StreamSettings s)`
  - `class Backoff { Backoff({List<Duration> steps}); Duration next(); void reset(); }`

- [ ] **Step 1: Write the failing tests**

`bitrate_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  StreamSettings s(int w, int h, int fps) =>
      StreamSettings.defaults.copyWith(width: w, height: h, fps: fps);

  test('1080p30 is a few Mbit/s', () {
    final b = targetBitrateBps(s(1920, 1080, 30));
    expect(b, inInclusiveRange(3000000, 8000000));
  });

  test('scales with pixels and fps', () {
    expect(targetBitrateBps(s(3840, 2160, 60)),
        greaterThan(targetBitrateBps(s(1920, 1080, 60))));
    expect(targetBitrateBps(s(1920, 1080, 60)),
        greaterThan(targetBitrateBps(s(1920, 1080, 30))));
  });

  test('is clamped to 100 Mbit/s and at least 1 Mbit/s', () {
    expect(targetBitrateBps(s(7680, 4320, 120)), 100000000);
    expect(targetBitrateBps(s(320, 240, 5)), 1000000);
  });
}
```

`backoff_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  test('steps up then stays at the last step', () {
    final b = Backoff(steps: const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 5),
    ]);
    expect(b.next(), const Duration(seconds: 1));
    expect(b.next(), const Duration(seconds: 2));
    expect(b.next(), const Duration(seconds: 5));
    expect(b.next(), const Duration(seconds: 5));
  });

  test('reset starts over', () {
    final b = Backoff();
    final first = b.next();
    b.next();
    b.reset();
    expect(b.next(), first);
  });
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/bitrate_test.dart test/backoff_test.dart` → FAIL.

- [ ] **Step 3: Write minimal implementation**

`bitrate.dart`:
```dart
import 'models.dart';

/// Heuristic H.264/VP8-class bitrate: ~0.07 bit per pixel per frame, clamped.
/// 1080p30 ≈ 4.4 Mbit/s, 4K60 ≈ 35 Mbit/s, 8K24 ≈ 93 Mbit/s.
int targetBitrateBps(StreamSettings s) {
  final raw = (s.width * s.height * s.fps * 0.07).round();
  return raw.clamp(1000000, 100000000);
}
```

`backoff.dart`:
```dart
class Backoff {
  Backoff({
    this.steps = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 15),
    ],
  });

  final List<Duration> steps;
  int _i = 0;

  Duration next() {
    final d = steps[_i];
    if (_i < steps.length - 1) _i++;
    return d;
  }

  void reset() => _i = 0;
}
```

`discovery.dart`:
```dart
const String serviceType = '_pcphonecam._tcp';

class PhoneEndpoint {
  const PhoneEndpoint({
    required this.name,
    required this.deviceId,
    required this.host,
    required this.port,
  });

  final String name;
  final String deviceId;
  final String host;
  final int port;

  @override
  bool operator ==(Object other) =>
      other is PhoneEndpoint &&
      other.deviceId == deviceId &&
      other.host == host &&
      other.port == port;

  @override
  int get hashCode => Object.hash(deviceId, host, port);
}
```

`transport.dart`:
```dart
import 'package:flutter/widgets.dart';

import 'discovery.dart';
import 'models.dart';

enum TransportState {
  idle,
  connecting,
  authenticating,
  connected,
  reconnecting,
  failed,
  closed,
}

abstract interface class Transport {
  Stream<TransportState> get state;
  TransportState get currentState;
  Future<void> dispose();
}

abstract interface class SenderTransport implements Transport {
  /// Starts accepting connections. Returns the signaling port.
  Future<int> start();
  Future<void> stop();

  StreamSettings get settings;
  Stream<StreamSettings> get settingsChanges;

  /// Phone-side change of settings (phone is the authority).
  Future<void> applySettings(StreamSettings s);
}

abstract interface class ReceiverTransport implements Transport {
  Future<void> connect(
    PhoneEndpoint endpoint, {
    required String credentialId,
    required String secret,
    bool remember = false,
  });
  Future<void> disconnect();

  Future<void> requestSettings(StreamSettings s);
  StreamSettings? get effectiveSettings;
  CameraCapabilities? get capabilities;
  Stream<void> get settingsChanges;
  Stream<String> get rejections;

  /// Emitted when the phone grants a "remember this PC" credential.
  Stream<({String id, String secret})> get trustedGrants;

  /// Reason of the last authentication failure (`bad_credentials`,
  /// `locked_out`, `busy`, ...), null if none.
  String? get lastAuthFailure;

  Widget buildVideoView({required int quarterTurns});
}
```
(`core/pubspec.yaml` already depends on Flutter via the package template.)

Add exports for all four files to `pcphonecam_core.dart`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test` (whole core) → PASS

- [ ] **Step 5: Commit**

```bash
git add packages/core
git commit -m "feat(core): transport interfaces, bitrate heuristic, backoff, discovery types"
```

---

### Task 8: WebRTC sender and receiver

**Files:**
- Create: `packages/core/lib/src/webrtc/sender.dart`, `packages/core/lib/src/webrtc/receiver.dart`, `packages/core/lib/webrtc.dart`
- Test: `packages/core/test/webrtc_offer_auth_test.dart` (pure-logic parts), hardware verification in Task 15

**Interfaces:**
- Consumes: everything from Tasks 1–7.
- Produces:
  - `class WebRtcSenderTransport implements SenderTransport { WebRtcSenderTransport({required PinService pin, required TrustedStore trusted, required Future<CameraCapabilities> Function() loadCapabilities, required String pcLabelFallback}); }`
  - `class WebRtcReceiverTransport implements ReceiverTransport { WebRtcReceiverTransport(); }`
  - `String offerMac(Uint8List key, String sdp)`, `String answerMac(Uint8List key, String sdp)`, `bool validateRequest(CameraCapabilities caps, StreamSettings requested)` (pure, in `webrtc/policy.dart`, exported from `pcphonecam_core.dart`).

This task mixes pure policy (unit tested) with `flutter_webrtc` wiring (verified on hardware in Task 15, since WebRTC cannot be unit tested without devices).

- [ ] **Step 1: Write the failing test for the pure policy**

`packages/core/test/webrtc_offer_auth_test.dart`:
```dart
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

void main() {
  final key = Uint8List.fromList(List.filled(32, 7));

  test('offer MAC does not validate as answer MAC (no reflection)', () {
    expect(macEquals(offerMac(key, 'sdp'), answerMac(key, 'sdp')), isFalse);
  });

  test('tampered SDP fails verification (review focus 3)', () {
    final mac = offerMac(key, 'v=0 original');
    expect(macEquals(mac, offerMac(key, 'v=0 tampered')), isFalse);
  });

  test('wrong key fails verification (review focus 3)', () {
    final other = Uint8List.fromList(List.filled(32, 9));
    expect(macEquals(offerMac(key, 'sdp'), offerMac(other, 'sdp')), isFalse);
  });

  final caps = CameraCapabilities({
    CameraFacing.back: [
      const CameraMode(3840, 2160, 60),
      const CameraMode(1920, 1080, 120),
    ],
  });

  test('validateRequest accepts a supported mode', () {
    final r = StreamSettings.defaults
        .copyWith(width: 3840, height: 2160, fps: 30);
    expect(validateRequest(caps, r), isNull);
  });

  test('validateRequest rejects unsupported mode with reason '
      '(review focus 2)', () {
    final r = StreamSettings.defaults
        .copyWith(width: 7680, height: 4320, fps: 120);
    expect(validateRequest(caps, r), 'unsupported_mode');
  });

  test('validateRequest rejects fps above the mode maximum', () {
    final r = StreamSettings.defaults
        .copyWith(width: 3840, height: 2160, fps: 120);
    expect(validateRequest(caps, r), 'unsupported_mode');
  });

  test('validateRequest rejects a camera that does not exist', () {
    final r = StreamSettings.defaults.copyWith(camera: CameraFacing.front);
    expect(validateRequest(caps, r), 'unsupported_mode');
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/webrtc_offer_auth_test.dart` → FAIL.

- [ ] **Step 3: Write the policy**

`packages/core/lib/src/webrtc/policy.dart`:
```dart
import 'dart:typed_data';

import '../crypto/srp.dart';
import '../models.dart';

String offerMac(Uint8List key, String sdp) => messageMac(key, 'offer', sdp);
String answerMac(Uint8List key, String sdp) => messageMac(key, 'answer', sdp);

/// Returns null if [requested] is supported, otherwise a rejection reason.
String? validateRequest(CameraCapabilities caps, StreamSettings requested) {
  if (!caps.supports(requested.camera, requested.width, requested.height,
      requested.fps)) {
    return 'unsupported_mode';
  }
  return null;
}
```
Export it from `pcphonecam_core.dart`.

- [ ] **Step 4: Write the sender**

`packages/core/lib/src/webrtc/sender.dart`:
```dart
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../auth/pin_service.dart';
import '../auth/trusted_store.dart';
import '../bitrate.dart';
import '../crypto/srp.dart';
import '../messages.dart';
import '../models.dart';
import '../signaling/channel.dart';
import '../signaling/handshake.dart';
import '../signaling/server.dart';
import '../transport.dart';
import 'policy.dart';

class WebRtcSenderTransport implements SenderTransport {
  WebRtcSenderTransport({
    required this.pin,
    required this.trusted,
    required this.loadCapabilities,
    StreamSettings initial = StreamSettings.defaults,
  }) : _settings = initial;

  final PinService pin;
  final TrustedStore trusted;
  final Future<CameraCapabilities> Function() loadCapabilities;

  late final SignalingServer _server = SignalingServer(onChannel: _serve);
  final _state = StreamController<TransportState>.broadcast();
  final _settingsChanges = StreamController<StreamSettings>.broadcast();
  TransportState _current = TransportState.idle;
  StreamSettings _settings;
  CameraCapabilities _caps = CameraCapabilities({});

  bool _busy = false;
  RTCPeerConnection? _pc;
  MediaStream? _media;
  RTCDataChannel? _control;
  Uint8List? _key;
  String? _credentialId;

  @override
  Stream<TransportState> get state => _state.stream;
  @override
  TransportState get currentState => _current;
  @override
  StreamSettings get settings => _settings;
  @override
  Stream<StreamSettings> get settingsChanges => _settingsChanges.stream;

  void _set(TransportState s) {
    _current = s;
    _state.add(s);
  }

  @override
  Future<int> start() async {
    _caps = await loadCapabilities();
    final port = await _server.start();
    _set(TransportState.idle);
    return port;
  }

  @override
  Future<void> stop() async {
    await _teardown();
    await _server.stop();
    _set(TransportState.closed);
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _state.close();
    await _settingsChanges.close();
  }

  Future<void> _serve(MessageChannel ch) async {
    if (_busy) {
      ch.send(const AuthFail('busy'));
      await ch.close();
      return;
    }
    _busy = true;
    _set(TransportState.authenticating);
    try {
      final auth = await runServerHandshake(
        ch,
        lookup: (id) => id == pinCredentialId ? pin.verifier : trusted.lookup(id),
        guard: pin,
      );
      _key = auth.sessionKey;
      _credentialId = auth.credentialId;
      _set(TransportState.connecting);
      await _negotiate(ch);
      _set(TransportState.connected);
    } catch (_) {
      await _teardown();
      _set(TransportState.idle);
    } finally {
      await ch.close();
    }
  }

  Future<void> _negotiate(MessageChannel ch) async {
    await _openMedia();
    final pc = await createPeerConnection({
      'sdpSemantics': 'unified-plan',
      'iceServers': <Map<String, Object?>>[],
    });
    _pc = pc;

    for (final t in _media!.getTracks()) {
      await pc.addTrack(t, _media!);
    }
    final control = await pc.createDataChannel(
        'control', RTCDataChannelInit()..ordered = true);
    _control = control;
    control.onMessage = _onControlMessage;
    control.onDataChannelState = (s) {
      if (s == RTCDataChannelState.RTCDataChannelOpen) _sendState();
    };
    pc.onConnectionState = (s) {
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          s == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
          s == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        unawaited(_teardown().then((_) => _set(TransportState.idle)));
      }
    };

    final offer = await pc.createOffer();
    await pc.setLocalDescription(offer);
    await _waitIceComplete(pc);
    final local = (await pc.getLocalDescription())!;
    ch.send(Offer(local.sdp!, offerMac(_key!, local.sdp!)));

    final reply = await ch.receive();
    if (reply is! Answer ||
        !macEquals(reply.mac, answerMac(_key!, reply.sdp))) {
      throw ProtocolException('bad answer');
    }
    await pc.setRemoteDescription(RTCSessionDescription(reply.sdp, 'answer'));
    await _applyEncoding();
  }

  Future<void> _waitIceComplete(RTCPeerConnection pc) async {
    if (pc.iceGatheringState ==
        RTCIceGatheringState.RTCIceGatheringStateComplete) {
      return;
    }
    final done = Completer<void>();
    pc.onIceGatheringState = (s) {
      if (s == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !done.isCompleted) {
        done.complete();
      }
    };
    await done.future.timeout(const Duration(seconds: 4), onTimeout: () {});
  }

  Future<MediaStream> _capture(StreamSettings s) {
    return navigator.mediaDevices.getUserMedia({
      'audio': s.audioEnabled,
      'video': {
        'facingMode': s.camera == CameraFacing.front ? 'user' : 'environment',
        'width': {'ideal': s.width},
        'height': {'ideal': s.height},
        'frameRate': {'ideal': s.fps},
      },
    });
  }

  Future<void> _openMedia() async {
    _media = await _capture(_settings);
  }

  Future<void> _applyEncoding() async {
    final pc = _pc;
    if (pc == null) return;
    for (final sender in await pc.getSenders()) {
      if (sender.track?.kind != 'video') continue;
      final p = sender.parameters;
      p.degradationPreference =
          RTCDegradationPreference.MAINTAIN_FRAMERATE;
      final encodings = p.encodings ?? [RTCRtpEncoding()];
      for (final e in encodings) {
        e.maxBitrate = targetBitrateBps(_settings);
        e.maxFramerate = _settings.fps;
      }
      p.encodings = encodings;
      await sender.setParameters(p);
    }
  }

  @override
  Future<void> applySettings(StreamSettings s) async {
    final reason = validateRequest(_caps, s);
    if (reason != null) throw ArgumentError(reason);
    final needsRecapture = s.width != _settings.width ||
        s.height != _settings.height ||
        s.fps != _settings.fps ||
        s.camera != _settings.camera ||
        s.audioEnabled != _settings.audioEnabled;
    _settings = s;
    if (needsRecapture && _pc != null) {
      final fresh = await _capture(s);
      final old = _media;
      for (final sender in await _pc!.getSenders()) {
        final kind = sender.track?.kind;
        if (kind == null) continue;
        final replacement = fresh.getTracks().where((t) => t.kind == kind);
        await sender.replaceTrack(replacement.isEmpty ? null : replacement.first);
      }
      _media = fresh;
      for (final t in old?.getTracks() ?? <MediaStreamTrack>[]) {
        await t.stop();
      }
      await _applyEncoding();
    }
    _settingsChanges.add(_settings);
    _sendState();
  }

  void _sendState() {
    final c = _control;
    if (c == null || c.state != RTCDataChannelState.RTCDataChannelOpen) return;
    c.send(RTCDataChannelMessage(
        encodeMessage(SettingsState(_settings, _caps))));
  }

  Future<void> _onControlMessage(RTCDataChannelMessage raw) async {
    if (raw.isBinary) return;
    final Message m;
    try {
      m = decodeMessage(raw.text);
    } on FormatException {
      return; // ignore garbage on the control channel
    }
    switch (m) {
      case SettingsRequest(:final settings):
        final reason = validateRequest(_caps, settings);
        if (reason != null) {
          _control?.send(RTCDataChannelMessage(
              encodeMessage(SettingsRejected(reason))));
          return;
        }
        try {
          await applySettings(settings);
        } catch (_) {
          _control?.send(RTCDataChannelMessage(
              encodeMessage(const SettingsRejected('apply_failed'))));
        }
      case RememberRequest():
        if (_credentialId == pinCredentialId) {
          final g = await trusted.add('PC ${trusted.entries.length + 1}');
          _control?.send(RTCDataChannelMessage(
              encodeMessage(TrustedGrant(g.id, g.secret))));
        }
      default:
        break;
    }
  }

  Future<void> _teardown() async {
    final pc = _pc;
    _pc = null;
    _control = null;
    for (final t in _media?.getTracks() ?? <MediaStreamTrack>[]) {
      await t.stop();
    }
    await _media?.dispose();
    _media = null;
    await pc?.close();
    _key = null;
    _credentialId = null;
    _busy = false;
  }
}
```

- [ ] **Step 5: Write the receiver**

`packages/core/lib/src/webrtc/receiver.dart`:
```dart
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../backoff.dart';
import '../crypto/srp.dart';
import '../discovery.dart';
import '../messages.dart';
import '../models.dart';
import '../signaling/channel.dart';
import '../signaling/handshake.dart';
import '../transport.dart';
import 'policy.dart';

class WebRtcReceiverTransport implements ReceiverTransport {
  final _state = StreamController<TransportState>.broadcast();
  final _settingsChanges = StreamController<void>.broadcast();
  final _rejections = StreamController<String>.broadcast();
  final _grants =
      StreamController<({String id, String secret})>.broadcast();
  final _renderer = RTCVideoRenderer();
  final _backoff = Backoff();

  TransportState _current = TransportState.idle;
  RTCPeerConnection? _pc;
  RTCDataChannel? _control;
  StreamSettings? _effective;
  CameraCapabilities? _caps;
  String? _lastFailure;
  bool _rendererReady = false;

  // Kept for automatic reconnect.
  PhoneEndpoint? _endpoint;
  String? _credentialId;
  String? _secret;
  bool _remember = false;
  bool _wantConnected = false;

  @override
  Stream<TransportState> get state => _state.stream;
  @override
  TransportState get currentState => _current;
  @override
  StreamSettings? get effectiveSettings => _effective;
  @override
  CameraCapabilities? get capabilities => _caps;
  @override
  Stream<void> get settingsChanges => _settingsChanges.stream;
  @override
  Stream<String> get rejections => _rejections.stream;
  @override
  Stream<({String id, String secret})> get trustedGrants => _grants.stream;
  @override
  String? get lastAuthFailure => _lastFailure;

  void _set(TransportState s) {
    _current = s;
    _state.add(s);
  }

  @override
  Future<void> connect(
    PhoneEndpoint endpoint, {
    required String credentialId,
    required String secret,
    bool remember = false,
  }) async {
    _endpoint = endpoint;
    _credentialId = credentialId;
    _secret = secret;
    _remember = remember;
    _wantConnected = true;
    _lastFailure = null;
    _backoff.reset();
    await _attempt();
  }

  Future<void> _attempt() async {
    if (!_rendererReady) {
      await _renderer.initialize();
      _rendererReady = true;
    }
    _set(_current == TransportState.reconnecting
        ? TransportState.reconnecting
        : TransportState.connecting);
    WebSocket? ws;
    try {
      ws = await WebSocket.connect('ws://${_endpoint!.host}:${_endpoint!.port}')
          .timeout(const Duration(seconds: 5));
      final ch = WebSocketMessageChannel(ws);
      final key = await runClientHandshake(ch,
          credentialId: _credentialId!, secret: _secret!);

      final offer = await ch.receive();
      if (offer is! Offer || !macEquals(offer.mac, offerMac(key, offer.sdp))) {
        throw ProtocolException('bad offer');
      }

      final pc = await createPeerConnection({
        'sdpSemantics': 'unified-plan',
        'iceServers': <Map<String, Object?>>[],
      });
      _pc = pc;
      pc.onTrack = (e) {
        if (e.streams.isNotEmpty) _renderer.srcObject = e.streams.first;
      };
      pc.onDataChannel = (dc) {
        _control = dc;
        dc.onMessage = _onControl;
        dc.onDataChannelState = (s) {
          if (s == RTCDataChannelState.RTCDataChannelOpen && _remember) {
            dc.send(RTCDataChannelMessage(
                encodeMessage(const RememberRequest())));
          }
        };
      };
      pc.onConnectionState = (s) {
        if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          _backoff.reset();
          _set(TransportState.connected);
        } else if (s ==
                RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
            s == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
          unawaited(_onLost());
        }
      };

      await pc.setRemoteDescription(RTCSessionDescription(offer.sdp, 'offer'));
      final answer = await pc.createAnswer();
      await pc.setLocalDescription(answer);
      await _waitIceComplete(pc);
      final local = (await pc.getLocalDescription())!;
      ch.send(Answer(local.sdp!, answerMac(key, local.sdp!)));
      await ch.close();
    } on AuthException catch (e) {
      _lastFailure = e.reason;
      _wantConnected = false; // never retry a rejected credential
      _set(TransportState.failed);
    } catch (_) {
      await ws?.close();
      await _onLost();
    }
  }

  Future<void> _waitIceComplete(RTCPeerConnection pc) async {
    if (pc.iceGatheringState ==
        RTCIceGatheringState.RTCIceGatheringStateComplete) {
      return;
    }
    final done = Completer<void>();
    pc.onIceGatheringState = (s) {
      if (s == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !done.isCompleted) {
        done.complete();
      }
    };
    await done.future.timeout(const Duration(seconds: 4), onTimeout: () {});
  }

  Future<void> _onLost() async {
    await _closePeer();
    if (!_wantConnected) return;
    _set(TransportState.reconnecting);
    await Future<void>.delayed(_backoff.next());
    if (_wantConnected) await _attempt();
  }

  void _onControl(RTCDataChannelMessage raw) {
    if (raw.isBinary) return;
    final Message m;
    try {
      m = decodeMessage(raw.text);
    } on FormatException {
      return;
    }
    switch (m) {
      case SettingsState(:final effective, :final capabilities):
        _effective = effective;
        _caps = capabilities;
        _settingsChanges.add(null);
      case SettingsRejected(:final reason):
        _rejections.add(reason);
      case TrustedGrant(:final id, :final secret):
        _grants.add((id: id, secret: secret));
      default:
        break;
    }
  }

  @override
  Future<void> requestSettings(StreamSettings s) async {
    _control?.send(
        RTCDataChannelMessage(encodeMessage(SettingsRequest(s))));
  }

  @override
  Widget buildVideoView({required int quarterTurns}) => RotatedBox(
        quarterTurns: quarterTurns,
        child: RTCVideoView(_renderer,
            objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain),
      );

  Future<void> _closePeer() async {
    final pc = _pc;
    _pc = null;
    _control = null;
    _renderer.srcObject = null;
    await pc?.close();
  }

  @override
  Future<void> disconnect() async {
    _wantConnected = false;
    await _closePeer();
    _set(TransportState.closed);
  }

  @override
  Future<void> dispose() async {
    await disconnect();
    await _renderer.dispose();
    await _state.close();
    await _settingsChanges.close();
    await _rejections.close();
    await _grants.close();
  }
}
```

`packages/core/lib/webrtc.dart`:
```dart
export 'src/webrtc/sender.dart';
export 'src/webrtc/receiver.dart';
```

- [ ] **Step 6: Run tests and analyzer**

Run: `flutter test test/webrtc_offer_auth_test.dart` → PASS
Run: `flutter analyze` (in `packages/core`) → no errors. Fix any API-name mismatches against the installed `flutter_webrtc` version (property names such as `RTCRtpParameters.degradationPreference` and `RTCRtpEncoding.maxFramerate` are the most likely to differ; adjust to what the installed package exposes — the behavior to preserve is: cap bitrate at `targetBitrateBps`, cap frame rate at `settings.fps`, prefer keeping frame rate).

- [ ] **Step 7: Commit**

```bash
git add packages/core
git commit -m "feat(core): WebRTC sender/receiver transports with authenticated signaling"
```

> Review focus 5 (second PC while busy) is covered by the `_busy` check in `_serve`. Its automated test is added in Task 8b below using an injectable session runner so it needs no WebRTC.

---

### Task 8b: Busy refusal test seam

**Files:**
- Modify: `packages/core/lib/src/webrtc/sender.dart` (extract the busy gate into a small class)
- Create: `packages/core/lib/src/signaling/busy_gate.dart`
- Test: `packages/core/test/busy_gate_test.dart`

**Interfaces:**
- Produces: `class BusyGate { Future<void> run(MessageChannel ch, Future<void> Function() session); bool get isBusy; }` — refuses with `AuthFail('busy')` and closes the channel if a session is running.

- [ ] **Step 1: Write the failing test**

```dart
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:pcphonecam_core/testing.dart';

void main() {
  test('second client is refused while first session runs (review focus 5)',
      () async {
    final gate = BusyGate();
    final release = Completer<void>();
    final (a1, _) = MemoryChannel.pair();
    final first = gate.run(a1, () => release.future);
    expect(gate.isBusy, isTrue);

    final (a2, b2) = MemoryChannel.pair();
    await gate.run(a2, () async => fail('must not run'));
    final msg = await b2.receive();
    expect(msg, isA<AuthFail>());
    expect((msg as AuthFail).reason, 'busy');

    release.complete();
    await first;
    expect(gate.isBusy, isFalse);
  });

  test('gate frees even when the session throws', () async {
    final gate = BusyGate();
    final (a, _) = MemoryChannel.pair();
    await gate.run(a, () async => throw StateError('boom'));
    expect(gate.isBusy, isFalse);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/busy_gate_test.dart` → FAIL.

- [ ] **Step 3: Implement and use it in the sender**

`busy_gate.dart`:
```dart
import '../messages.dart';
import 'channel.dart';

class BusyGate {
  bool _busy = false;
  bool get isBusy => _busy;

  Future<void> run(MessageChannel ch, Future<void> Function() session) async {
    if (_busy) {
      ch.send(const AuthFail('busy'));
      await ch.close();
      return;
    }
    _busy = true;
    try {
      await session();
    } catch (_) {
      // Session failures are handled by the caller's own teardown.
    } finally {
      _busy = false;
    }
  }
}
```
In `sender.dart`, add `final _gate = BusyGate();`, change `_serve` to
```dart
Future<void> _serve(MessageChannel ch) => _gate.run(ch, () async {
      _set(TransportState.authenticating);
      try {
        ...existing handshake + negotiate body...
      } catch (_) {
        await _teardown();
        _set(TransportState.idle);
      } finally {
        await ch.close();
      }
    });
```
and remove the `_busy` field and its assignments (including in `_teardown`). Export `busy_gate.dart`.

- [ ] **Step 4: Run tests**

Run: `flutter test` (core) → PASS; `flutter analyze` → clean.

- [ ] **Step 5: Commit**

```bash
git add packages/core
git commit -m "feat(core): refuse second client while a session is active"
```

---

### Task 9: Phone — Camera2 capability query

**Files:**
- Create: `apps/phone_app/android/app/src/main/kotlin/dev/pcphonecam/phone_app/CameraCapabilitiesPlugin.kt`, `apps/phone_app/lib/camera_capabilities_source.dart`
- Modify: `apps/phone_app/android/app/src/main/kotlin/dev/pcphonecam/phone_app/MainActivity.kt`, `apps/phone_app/android/app/src/main/AndroidManifest.xml`, `apps/phone_app/android/app/build.gradle(.kts)` (minSdk 24)
- Test: `apps/phone_app/test/camera_capabilities_source_test.dart`

**Interfaces:**
- Consumes: `CameraCapabilities.fromPlatform` (Task 1).
- Produces: `abstract interface class CameraCapabilitiesSource { Future<CameraCapabilities> load(); }`, `class PlatformCameraCapabilitiesSource implements CameraCapabilitiesSource` (method channel `dev.pcphonecam/camera`, method `getCapabilities`), `class FakeCameraCapabilitiesSource`.

- [ ] **Step 1: Write the failing test**

```dart
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:phone_app/camera_capabilities_source.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('parses and merges the platform payload', () async {
    const channel = MethodChannel('dev.pcphonecam/camera');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getCapabilities');
      return {
        'back': [
          {'width': 3840, 'height': 2160, 'maxFps': 30},
          {'width': 3840, 'height': 2160, 'maxFps': 60},
        ],
        'front': [
          {'width': 1920, 'height': 1080, 'maxFps': 30},
        ],
      };
    });
    final caps = await PlatformCameraCapabilitiesSource().load();
    expect(caps.supports(CameraFacing.back, 3840, 2160, 60), isTrue);
    expect(caps.supports(CameraFacing.front, 1920, 1080, 30), isTrue);
    expect(caps.supports(CameraFacing.front, 3840, 2160, 30), isFalse);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd apps/phone_app; flutter test test/camera_capabilities_source_test.dart` → FAIL.

- [ ] **Step 3: Implement**

`apps/phone_app/lib/camera_capabilities_source.dart`:
```dart
import 'package:flutter/services.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

abstract interface class CameraCapabilitiesSource {
  Future<CameraCapabilities> load();
}

class PlatformCameraCapabilitiesSource implements CameraCapabilitiesSource {
  static const _channel = MethodChannel('dev.pcphonecam/camera');

  @override
  Future<CameraCapabilities> load() async {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getCapabilities');
    return CameraCapabilities.fromPlatform(raw ?? const {});
  }
}
```

`CameraCapabilitiesPlugin.kt`:
```kotlin
package dev.pcphonecam.phone_app

import android.content.Context
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class CameraCapabilitiesPlugin(private val context: Context) :
    MethodChannel.MethodCallHandler {

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "getCapabilities") {
            result.notImplemented()
            return
        }
        try {
            val mgr = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
            val out = HashMap<String, MutableList<Map<String, Int>>>()
            for (id in mgr.cameraIdList) {
                val ch = mgr.getCameraCharacteristics(id)
                val facing = when (ch.get(CameraCharacteristics.LENS_FACING)) {
                    CameraCharacteristics.LENS_FACING_FRONT -> "front"
                    CameraCharacteristics.LENS_FACING_BACK -> "back"
                    else -> continue
                }
                val map = ch.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
                    ?: continue
                val list = out.getOrPut(facing) { mutableListOf() }
                for (size in map.getOutputSizes(SurfaceTexture::class.java) ?: emptyArray()) {
                    val minDuration =
                        map.getOutputMinFrameDuration(SurfaceTexture::class.java, size)
                    val fps =
                        if (minDuration > 0) (1_000_000_000L / minDuration).toInt() else 30
                    list.add(
                        mapOf("width" to size.width, "height" to size.height, "maxFps" to fps)
                    )
                }
            }
            result.success(out)
        } catch (e: Exception) {
            result.error("camera_error", e.message, null)
        }
    }
}
```

`MainActivity.kt`:
```kotlin
package dev.pcphonecam.phone_app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.pcphonecam/camera")
            .setMethodCallHandler(CameraCapabilitiesPlugin(this))
    }
}
```

`AndroidManifest.xml` — add inside `<manifest>` above `<application>`:
```xml
<uses-permission android:name="android.permission.INTERNET"/>
<uses-permission android:name="android.permission.CAMERA"/>
<uses-permission android:name="android.permission.RECORD_AUDIO"/>
<uses-permission android:name="android.permission.MODIFY_AUDIO_SETTINGS"/>
<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
<uses-permission android:name="android.permission.ACCESS_WIFI_STATE"/>
<uses-permission android:name="android.permission.CHANGE_WIFI_MULTICAST_STATE"/>
<uses-permission android:name="android.permission.WAKE_LOCK"/>
<uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_CAMERA"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_MICROPHONE"/>
<uses-feature android:name="android.hardware.camera" android:required="true"/>
```
In `build.gradle`, set `minSdk = 24` (flutter_webrtc requirement).

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/camera_capabilities_source_test.dart` → PASS

- [ ] **Step 5: Commit**

```bash
git add apps/phone_app
git commit -m "feat(phone): Camera2 capability query via platform channel"
```

---

### Task 10: Phone — controller, mDNS advertise, foreground service

**Files:**
- Create: `apps/phone_app/lib/phone_controller.dart`, `apps/phone_app/lib/advertiser.dart`, `apps/phone_app/lib/foreground.dart`, `apps/phone_app/lib/prefs_store.dart`
- Test: `apps/phone_app/test/phone_controller_test.dart`

**Interfaces:**
- Consumes: `SenderTransport`, `PinService`, `TrustedStore`, `CameraCapabilities`, `serviceType`.
- Produces:
  - `abstract interface class Advertiser { Future<void> register({required String name, required String deviceId, required int port}); Future<void> unregister(); }` + `NsdAdvertiser`
  - `class PhoneController extends ChangeNotifier { PhoneController({required SenderTransport transport, required PinService pin, required TrustedStore trusted, required CameraCapabilitiesSource capabilities, required Advertiser advertiser, required String deviceId, required String deviceName, ForegroundController? foreground}); bool get streaming; String get pin; TransportState get connection; StreamSettings get settings; CameraCapabilities get caps; Future<void> startStreaming(); Future<void> stopStreaming(); Future<void> update(StreamSettings s); Future<void> revoke(String id); List<TrustedEntry> get trustedPcs; }`
  - `class SharedPrefsKeyValueStore implements KeyValueStore` (preloaded instance)

- [ ] **Step 1: Write the failing test**

```dart
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:phone_app/advertiser.dart';
import 'package:phone_app/camera_capabilities_source.dart';
import 'package:phone_app/phone_controller.dart';

class _FakeSender implements SenderTransport {
  final _s = StreamController<TransportState>.broadcast();
  final _c = StreamController<StreamSettings>.broadcast();
  bool started = false;
  StreamSettings _settings = StreamSettings.defaults;
  @override
  Stream<TransportState> get state => _s.stream;
  @override
  TransportState get currentState => TransportState.idle;
  @override
  StreamSettings get settings => _settings;
  @override
  Stream<StreamSettings> get settingsChanges => _c.stream;
  @override
  Future<int> start() async {
    started = true;
    return 4242;
  }
  @override
  Future<void> stop() async => started = false;
  @override
  Future<void> applySettings(StreamSettings s) async {
    _settings = s;
    _c.add(s);
  }
  @override
  Future<void> dispose() async {}
}

class _FakeCaps implements CameraCapabilitiesSource {
  @override
  Future<CameraCapabilities> load() async => CameraCapabilities({
        CameraFacing.back: [const CameraMode(1920, 1080, 60)],
      });
}

class _FakeAdvertiser implements Advertiser {
  int? port;
  String? deviceId;
  @override
  Future<void> register(
      {required String name, required String deviceId, required int port}) async {
    this.port = port;
    this.deviceId = deviceId;
  }
  @override
  Future<void> unregister() async => port = null;
}

void main() {
  test('startStreaming starts transport and advertises its port', () async {
    final t = _FakeSender();
    final adv = _FakeAdvertiser();
    final c = PhoneController(
      transport: t,
      pin: PinService(),
      trusted: TrustedStore(MemoryKeyValueStore()),
      capabilities: _FakeCaps(),
      advertiser: adv,
      deviceId: 'dev-1',
      deviceName: 'Test Phone',
    );
    await c.startStreaming();
    expect(c.streaming, isTrue);
    expect(adv.port, 4242);
    expect(adv.deviceId, 'dev-1');
    await c.stopStreaming();
    expect(c.streaming, isFalse);
    expect(adv.port, isNull);
  });

  test('update applies only supported settings', () async {
    final t = _FakeSender();
    final c = PhoneController(
      transport: t,
      pin: PinService(),
      trusted: TrustedStore(MemoryKeyValueStore()),
      capabilities: _FakeCaps(),
      advertiser: _FakeAdvertiser(),
      deviceId: 'd',
      deviceName: 'n',
    );
    await c.startStreaming();
    await c.update(StreamSettings.defaults.copyWith(fps: 60));
    expect(t.settings.fps, 60);
    await c.update(StreamSettings.defaults.copyWith(width: 7680, height: 4320));
    expect(t.settings.width, 1920); // unsupported request ignored
  });

  test('revoke removes a trusted PC', () async {
    final store = TrustedStore(MemoryKeyValueStore());
    final g = await store.add('PC');
    final c = PhoneController(
      transport: _FakeSender(),
      pin: PinService(),
      trusted: store,
      capabilities: _FakeCaps(),
      advertiser: _FakeAdvertiser(),
      deviceId: 'd',
      deviceName: 'n',
    );
    await c.revoke(g.id);
    expect(c.trustedPcs, isEmpty);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/phone_controller_test.dart` → FAIL.

- [ ] **Step 3: Implement**

Dependencies:
```powershell
cd apps/phone_app
flutter pub add flutter_webrtc nsd flutter_foreground_task shared_preferences permission_handler uuid
```

`advertiser.dart`:
```dart
import 'package:nsd/nsd.dart' as nsd;
import 'package:pcphonecam_core/pcphonecam_core.dart';

abstract interface class Advertiser {
  Future<void> register(
      {required String name, required String deviceId, required int port});
  Future<void> unregister();
}

class NsdAdvertiser implements Advertiser {
  nsd.Registration? _reg;

  @override
  Future<void> register(
      {required String name, required String deviceId, required int port}) async {
    await unregister();
    _reg = await nsd.register(nsd.Service(
      name: name,
      type: serviceType,
      port: port,
      txt: {'id': Uint8List.fromList(deviceId.codeUnits)},
    ));
  }

  @override
  Future<void> unregister() async {
    final r = _reg;
    _reg = null;
    if (r != null) await nsd.unregister(r);
  }
}
```
(add `import 'dart:typed_data';`). Note: `nsd` expects the service type with a trailing dot-less form like `_pcphonecam._tcp`.

`prefs_store.dart`:
```dart
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SharedPrefsKeyValueStore implements KeyValueStore {
  SharedPrefsKeyValueStore(this._prefs);
  final SharedPreferences _prefs;

  @override
  String? read(String key) => _prefs.getString(key);

  @override
  Future<void> write(String key, String value) => _prefs.setString(key, value);
}
```

`foreground.dart` (thin wrapper so the controller stays testable):
```dart
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

abstract interface class ForegroundController {
  Future<void> start();
  Future<void> stop();
}

class AndroidForegroundController implements ForegroundController {
  static void init() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'pcphonecam_stream',
        channelName: 'PCPhoneCam streaming',
        channelImportance: NotificationChannelImportance.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
  }

  @override
  Future<void> start() async {
    await FlutterForegroundTask.startService(
      notificationTitle: 'PCPhoneCam',
      notificationText: 'Streaming camera to your PC',
      serviceTypes: [
        ForegroundServiceTypes.camera,
        ForegroundServiceTypes.microphone,
      ],
    );
  }

  @override
  Future<void> stop() async {
    await FlutterForegroundTask.stopService();
  }
}
```
In `AndroidManifest.xml` inside `<application>` add the service declaration required by `flutter_foreground_task`:
```xml
<service
    android:name="com.pravera.flutter_foreground_task.service.ForegroundService"
    android:foregroundServiceType="camera|microphone"
    android:exported="false"/>
```
If the installed plugin version's API differs (option class names), keep the interface `ForegroundController` and adapt only this file.

`phone_controller.dart`:
```dart
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

import 'advertiser.dart';
import 'camera_capabilities_source.dart';
import 'foreground.dart';

class PhoneController extends ChangeNotifier {
  PhoneController({
    required this.transport,
    required PinService pin,
    required TrustedStore trusted,
    required CameraCapabilitiesSource capabilities,
    required Advertiser advertiser,
    required this.deviceId,
    required this.deviceName,
    ForegroundController? foreground,
  })  : _pin = pin,
        _trusted = trusted,
        _capsSource = capabilities,
        _advertiser = advertiser,
        _foreground = foreground {
    _subs.add(transport.state.listen((s) {
      connection = s;
      notifyListeners();
    }));
    _subs.add(transport.settingsChanges.listen((_) => notifyListeners()));
    _subs.add(_pin.changes.listen((_) => notifyListeners()));
  }

  final SenderTransport transport;
  final String deviceId;
  final String deviceName;
  final PinService _pin;
  final TrustedStore _trusted;
  final CameraCapabilitiesSource _capsSource;
  final Advertiser _advertiser;
  final ForegroundController? _foreground;
  final _subs = <StreamSubscription<Object?>>[];

  bool streaming = false;
  TransportState connection = TransportState.idle;
  CameraCapabilities caps = CameraCapabilities({});

  String get pin => _pin.pin;
  StreamSettings get settings => transport.settings;
  List<TrustedEntry> get trustedPcs => _trusted.entries;

  Future<void> startStreaming() async {
    caps = await _capsSource.load();
    await _foreground?.start();
    final port = await transport.start();
    await _advertiser.register(
        name: deviceName, deviceId: deviceId, port: port);
    streaming = true;
    notifyListeners();
  }

  Future<void> stopStreaming() async {
    await _advertiser.unregister();
    await transport.stop();
    await _foreground?.stop();
    streaming = false;
    notifyListeners();
  }

  Future<void> update(StreamSettings s) async {
    if (!caps.supports(s.camera, s.width, s.height, s.fps)) return;
    await transport.applySettings(s);
    notifyListeners();
  }

  Future<void> revoke(String id) async {
    await _trusted.remove(id);
    notifyListeners();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/phone_controller_test.dart` → PASS

- [ ] **Step 5: Commit**

```bash
git add apps/phone_app
git commit -m "feat(phone): controller, mDNS advertiser, foreground service"
```

---

### Task 11: Phone — UI and wiring

**Files:**
- Create: `apps/phone_app/lib/home_screen.dart`, `apps/phone_app/lib/settings_panel.dart`
- Modify: `apps/phone_app/lib/main.dart`
- Test: `apps/phone_app/test/settings_panel_test.dart`

**Interfaces:**
- Consumes: `PhoneController` (Task 10).
- Produces: `class SettingsPanel extends StatelessWidget { SettingsPanel({required StreamSettings settings, required CameraCapabilities caps, required ValueChanged<StreamSettings> onChanged}); }` — resolution/fps dropdowns list only supported modes.

- [ ] **Step 1: Write the failing test**

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:phone_app/settings_panel.dart';

void main() {
  final caps = CameraCapabilities({
    CameraFacing.back: [
      const CameraMode(3840, 2160, 60),
      const CameraMode(1920, 1080, 120),
    ],
    CameraFacing.front: [const CameraMode(1280, 720, 30)],
  });

  testWidgets('offers only supported resolutions for the selected camera',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsPanel(
          settings: StreamSettings.defaults.copyWith(
              width: 3840, height: 2160, fps: 30, camera: CameraFacing.back),
          caps: caps,
          onChanged: (_) {},
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('resolution')));
    await tester.pumpAndSettle();
    expect(find.text('3840×2160').last, findsOneWidget);
    expect(find.text('1920×1080').last, findsOneWidget);
    expect(find.text('1280×720'), findsNothing); // front-camera only
  });

  testWidgets('audio toggle reports the new settings', (tester) async {
    StreamSettings? changed;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsPanel(
          settings: StreamSettings.defaults.copyWith(
              width: 1920, height: 1080, fps: 30),
          caps: caps,
          onChanged: (s) => changed = s,
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('audio')));
    expect(changed!.audioEnabled, isFalse);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/settings_panel_test.dart` → FAIL.

- [ ] **Step 3: Implement**

`settings_panel.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

/// Shared by the phone UI. (The PC app has its own copy in `pc_app`; both are
/// small enough that sharing them would cost more than it saves.)
class SettingsPanel extends StatelessWidget {
  const SettingsPanel({
    super.key,
    required this.settings,
    required this.caps,
    required this.onChanged,
  });

  final StreamSettings settings;
  final CameraCapabilities caps;
  final ValueChanged<StreamSettings> onChanged;

  @override
  Widget build(BuildContext context) {
    final modes = caps.modesFor(settings.camera);
    final current = modes.where(
        (m) => m.width == settings.width && m.height == settings.height);
    final maxFps = current.isEmpty ? settings.fps : current.first.maxFps;
    final fpsOptions = <int>{
      for (final f in const [15, 24, 30, 60, 90, 120])
        if (f <= maxFps) f,
      maxFps,
    }.toList()
      ..sort();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<CameraFacing>(
          value: settings.camera,
          decoration: const InputDecoration(labelText: 'Camera'),
          items: [
            for (final f in CameraFacing.values)
              if (caps.modesFor(f).isNotEmpty)
                DropdownMenuItem(value: f, child: Text(f.name)),
          ],
          onChanged: (f) {
            if (f == null) return;
            final first = caps.modesFor(f).first;
            onChanged(settings.copyWith(
              camera: f,
              width: first.width,
              height: first.height,
              fps: settings.fps.clamp(1, first.maxFps),
            ));
          },
        ),
        DropdownButtonFormField<(int, int)>(
          key: const Key('resolution'),
          value: (settings.width, settings.height),
          decoration: const InputDecoration(labelText: 'Resolution'),
          items: [
            for (final m in modes)
              DropdownMenuItem(
                value: (m.width, m.height),
                child: Text('${m.width}×${m.height}'),
              ),
          ],
          onChanged: (r) {
            if (r == null) return;
            final mode = modes.firstWhere(
                (m) => m.width == r.$1 && m.height == r.$2);
            onChanged(settings.copyWith(
              width: r.$1,
              height: r.$2,
              fps: settings.fps.clamp(1, mode.maxFps),
            ));
          },
        ),
        DropdownButtonFormField<int>(
          key: const Key('fps'),
          value: fpsOptions.contains(settings.fps) ? settings.fps : null,
          decoration: const InputDecoration(labelText: 'Frame rate'),
          items: [
            for (final f in fpsOptions)
              DropdownMenuItem(value: f, child: Text('$f fps')),
          ],
          onChanged: (f) {
            if (f != null) onChanged(settings.copyWith(fps: f));
          },
        ),
        DropdownButtonFormField<StreamOrientation>(
          value: settings.orientation,
          decoration: const InputDecoration(labelText: 'Orientation'),
          items: const [
            DropdownMenuItem(
                value: StreamOrientation.landscape, child: Text('Landscape')),
            DropdownMenuItem(
                value: StreamOrientation.portrait, child: Text('Portrait')),
            DropdownMenuItem(
                value: StreamOrientation.landscapeReverse,
                child: Text('Landscape (reverse)')),
            DropdownMenuItem(
                value: StreamOrientation.portraitReverse,
                child: Text('Portrait (reverse)')),
          ],
          onChanged: (o) {
            if (o != null) onChanged(settings.copyWith(orientation: o));
          },
        ),
        SwitchListTile(
          key: const Key('audio'),
          title: const Text('Send audio'),
          value: settings.audioEnabled,
          onChanged: (v) => onChanged(settings.copyWith(audioEnabled: v)),
        ),
      ],
    );
  }
}
```

`home_screen.dart`:
```dart
import 'package:flutter/material.dart';

import 'phone_controller.dart';
import 'settings_panel.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.controller});
  final PhoneController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        return Scaffold(
          appBar: AppBar(title: const Text('PCPhoneCam')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(children: [
                    const Text('PIN'),
                    Text(c.pin,
                        key: const Key('pin'),
                        style: Theme.of(context)
                            .textTheme
                            .displayMedium
                            ?.copyWith(letterSpacing: 8)),
                    const SizedBox(height: 8),
                    Text('Status: ${c.connection.name}'),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: c.streaming ? c.stopStreaming : c.startStreaming,
                child: Text(c.streaming ? 'Stop' : 'Start streaming'),
              ),
              const SizedBox(height: 16),
              if (c.caps.modes.isNotEmpty)
                SettingsPanel(
                  settings: c.settings,
                  caps: c.caps,
                  onChanged: c.update,
                ),
              const SizedBox(height: 16),
              Text('Trusted PCs', style: Theme.of(context).textTheme.titleMedium),
              for (final e in c.trustedPcs)
                ListTile(
                  title: Text(e.label),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete),
                    onPressed: () => c.revoke(e.id),
                  ),
                ),
              if (c.trustedPcs.isEmpty) const Text('None yet'),
            ],
          ),
        );
      },
    );
  }
}
```

`main.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:pcphonecam_core/webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'advertiser.dart';
import 'camera_capabilities_source.dart';
import 'foreground.dart';
import 'home_screen.dart';
import 'phone_controller.dart';
import 'prefs_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AndroidForegroundController.init();
  await [Permission.camera, Permission.microphone, Permission.notification]
      .request();

  final prefs = await SharedPreferences.getInstance();
  final kv = SharedPrefsKeyValueStore(prefs);
  var deviceId = prefs.getString('device_id');
  if (deviceId == null) {
    deviceId = const Uuid().v4();
    await prefs.setString('device_id', deviceId);
  }

  final pin = PinService();
  final trusted = TrustedStore(kv);
  final caps = PlatformCameraCapabilitiesSource();
  final transport = WebRtcSenderTransport(
    pin: pin,
    trusted: trusted,
    loadCapabilities: caps.load,
  );
  final controller = PhoneController(
    transport: transport,
    pin: pin,
    trusted: trusted,
    capabilities: caps,
    advertiser: NsdAdvertiser(),
    deviceId: deviceId,
    deviceName: 'PCPhoneCam ${deviceId.substring(0, 4)}',
    foreground: AndroidForegroundController(),
  );
  runApp(MaterialApp(
    title: 'PCPhoneCam',
    theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
    darkTheme: ThemeData(
        colorSchemeSeed: Colors.indigo,
        brightness: Brightness.dark,
        useMaterial3: true),
    home: HomeScreen(controller: controller),
  ));
}
```
`PhoneController` loads capabilities in `startStreaming`; to show the settings before streaming, add one line at the end of its constructor body: `unawaited(_capsSource.load().then((c) { caps = c; notifyListeners(); }));`. (This is safe in the Task 10 tests, which use a fake source.)

- [ ] **Step 4: Run tests**

Run: `flutter test` in `apps/phone_app` → PASS; `flutter analyze` → clean.

- [ ] **Step 5: Commit**

```bash
git add apps/phone_app
git commit -m "feat(phone): home screen, settings panel, app wiring"
```

---

### Task 12: PC — discovery and remembered phones

**Files:**
- Create: `apps/pc_app/lib/discovery_service.dart`, `apps/pc_app/lib/remembered_phones.dart`, `apps/pc_app/lib/file_store.dart`
- Test: `apps/pc_app/test/remembered_phones_test.dart`, `apps/pc_app/test/discovery_parse_test.dart`

**Interfaces:**
- Consumes: `PhoneEndpoint`, `serviceType`, `KeyValueStore`.
- Produces:
  - `abstract interface class DiscoveryService { Stream<List<PhoneEndpoint>> get phones; Future<void> start(); Future<void> stop(); }` + `MdnsDiscoveryService`
  - `PhoneEndpoint? parseManualAddress(String input)` — accepts `host` or `host:port`; default port none → returns null (port is required, e.g. `192.168.1.20:4242`)
  - `class RememberedPhones { RememberedPhones(KeyValueStore kv); ({String id, String secret})? lookup(String deviceId); Future<void> save(String deviceId, String id, String secret); Future<void> forget(String deviceId); }`
  - `class JsonFileStore implements KeyValueStore` — loads synchronously at construction (file path given)

- [ ] **Step 1: Write the failing tests**

`remembered_phones_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:pc_app/remembered_phones.dart';

void main() {
  test('save, lookup, forget', () async {
    final r = RememberedPhones(MemoryKeyValueStore());
    expect(r.lookup('phone-1'), isNull);
    await r.save('phone-1', 'tok-id', 'tok-secret');
    expect(r.lookup('phone-1')!.id, 'tok-id');
    expect(r.lookup('phone-1')!.secret, 'tok-secret');
    await r.forget('phone-1');
    expect(r.lookup('phone-1'), isNull);
  });

  test('persists through the key-value store', () async {
    final kv = MemoryKeyValueStore();
    await RememberedPhones(kv).save('p', 'i', 's');
    expect(RememberedPhones(kv).lookup('p')!.secret, 's');
  });
}
```

`discovery_parse_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_app/discovery_service.dart';

void main() {
  test('parses host:port', () {
    final e = parseManualAddress('192.168.1.20:4242')!;
    expect(e.host, '192.168.1.20');
    expect(e.port, 4242);
  });

  test('rejects missing or invalid port and empty input', () {
    expect(parseManualAddress('192.168.1.20'), isNull);
    expect(parseManualAddress('192.168.1.20:abc'), isNull);
    expect(parseManualAddress('192.168.1.20:70000'), isNull);
    expect(parseManualAddress(''), isNull);
  });
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd apps/pc_app; flutter test` → FAIL.

- [ ] **Step 3: Implement**

```powershell
cd apps/pc_app
flutter pub add flutter_webrtc multicast_dns path_provider
```

`remembered_phones.dart`:
```dart
import 'dart:convert';

import 'package:pcphonecam_core/pcphonecam_core.dart';

class RememberedPhones {
  RememberedPhones(this._kv);

  static const _key = 'remembered_phones';
  final KeyValueStore _kv;

  Map<String, Map<String, String>> _load() {
    final raw = _kv.read(_key);
    if (raw == null) return {};
    return (jsonDecode(raw) as Map).map((k, v) =>
        MapEntry(k as String, (v as Map).cast<String, String>()));
  }

  ({String id, String secret})? lookup(String deviceId) {
    final e = _load()[deviceId];
    if (e == null) return null;
    return (id: e['id']!, secret: e['secret']!);
  }

  Future<void> save(String deviceId, String id, String secret) {
    final all = _load();
    all[deviceId] = {'id': id, 'secret': secret};
    return _kv.write(_key, jsonEncode(all));
  }

  Future<void> forget(String deviceId) {
    final all = _load()..remove(deviceId);
    return _kv.write(_key, jsonEncode(all));
  }
}
```

`file_store.dart`:
```dart
import 'dart:convert';
import 'dart:io';

import 'package:pcphonecam_core/pcphonecam_core.dart';

class JsonFileStore implements KeyValueStore {
  JsonFileStore(this._file) {
    if (_file.existsSync()) {
      try {
        _data.addAll((jsonDecode(_file.readAsStringSync()) as Map)
            .cast<String, String>());
      } catch (_) {
        // Corrupt file: start empty rather than crash.
      }
    }
  }

  final File _file;
  final _data = <String, String>{};

  @override
  String? read(String key) => _data[key];

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
    await _file.parent.create(recursive: true);
    await _file.writeAsString(jsonEncode(_data));
  }
}
```

`discovery_service.dart`:
```dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:multicast_dns/multicast_dns.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

abstract interface class DiscoveryService {
  Stream<List<PhoneEndpoint>> get phones;
  Future<void> start();
  Future<void> stop();
}

PhoneEndpoint? parseManualAddress(String input) {
  final parts = input.trim().split(':');
  if (parts.length != 2 || parts[0].isEmpty) return null;
  final port = int.tryParse(parts[1]);
  if (port == null || port < 1 || port > 65535) return null;
  return PhoneEndpoint(
      name: parts[0], deviceId: 'manual:${parts[0]}', host: parts[0], port: port);
}

class MdnsDiscoveryService implements DiscoveryService {
  final _controller = StreamController<List<PhoneEndpoint>>.broadcast();
  final _found = <String, PhoneEndpoint>{};
  Timer? _timer;
  MDnsClient? _client;
  bool _scanning = false;

  @override
  Stream<List<PhoneEndpoint>> get phones => _controller.stream;

  @override
  Future<void> start() async {
    _client = MDnsClient(rawDatagramSocketFactory: (host, port,
        {bool? reuseAddress, bool? reusePort, int? ttl}) {
      return RawDatagramSocket.bind(host, port,
          reuseAddress: true, reusePort: false, ttl: ttl ?? 1);
    });
    await _client!.start();
    await _scan();
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _scan());
  }

  Future<void> _scan() async {
    if (_scanning) return;
    _scanning = true;
    final seen = <String, PhoneEndpoint>{};
    try {
      final c = _client!;
      await for (final ptr in c.lookup<PtrResourceRecord>(
          ResourceRecordQuery.serverPointer('$serviceType.local'))) {
        await for (final srv in c.lookup<SrvResourceRecord>(
            ResourceRecordQuery.service(ptr.domainName))) {
          String deviceId = ptr.domainName;
          await for (final txt in c.lookup<TxtResourceRecord>(
              ResourceRecordQuery.text(ptr.domainName))) {
            for (final line in txt.text.split('\n')) {
              if (line.startsWith('id=')) deviceId = line.substring(3);
            }
          }
          await for (final ip in c.lookup<IPAddressResourceRecord>(
              ResourceRecordQuery.addressIPv4(srv.target))) {
            final name = ptr.domainName.split('.').first;
            seen[deviceId] = PhoneEndpoint(
              name: utf8.decode(utf8.encode(name), allowMalformed: true),
              deviceId: deviceId,
              host: ip.address.address,
              port: srv.port,
            );
            break;
          }
        }
      }
    } catch (_) {
      // Network hiccup: keep the previous list, try again next tick.
      _scanning = false;
      return;
    }
    _found
      ..clear()
      ..addAll(seen);
    _controller.add(_found.values.toList());
    _scanning = false;
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    _client?.stop();
    _client = null;
  }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test` in `apps/pc_app` → PASS

- [ ] **Step 5: Commit**

```bash
git add apps/pc_app
git commit -m "feat(pc): mDNS discovery, manual address parsing, remembered phones"
```

---

### Task 13: PC — controller and UI

**Files:**
- Create: `apps/pc_app/lib/pc_controller.dart`, `apps/pc_app/lib/connect_screen.dart`, `apps/pc_app/lib/viewer_screen.dart`, `apps/pc_app/lib/settings_panel.dart`
- Modify: `apps/pc_app/lib/main.dart`
- Create: `packages/core/lib/src/testing/fake_receiver.dart` (exported from `testing.dart`)
- Test: `apps/pc_app/test/pc_controller_test.dart`

**Interfaces:**
- Consumes: `ReceiverTransport`, `DiscoveryService`, `RememberedPhones`.
- Produces:
  - `class FakeReceiverTransport implements ReceiverTransport` (core `testing.dart`): records `connectCalls`, lets tests emit state/settings/grants.
  - `class PcController extends ChangeNotifier { PcController({required ReceiverTransport transport, required DiscoveryService discovery, required RememberedPhones remembered}); List<PhoneEndpoint> get phones; TransportState get connection; String? get error; Future<void> connectWithPin(PhoneEndpoint e, String pin, {bool remember}); Future<void> connectRemembered(PhoneEndpoint e); bool isRemembered(PhoneEndpoint e); Future<void> disconnect(); }`

- [ ] **Step 1: Write the failing test**

```dart
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pc_app/discovery_service.dart';
import 'package:pc_app/pc_controller.dart';
import 'package:pc_app/remembered_phones.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:pcphonecam_core/testing.dart';

class _Discovery implements DiscoveryService {
  final c = StreamController<List<PhoneEndpoint>>.broadcast();
  @override
  Stream<List<PhoneEndpoint>> get phones => c.stream;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
}

const phone = PhoneEndpoint(
    name: 'Pixel', deviceId: 'dev-1', host: '10.0.0.5', port: 4242);

void main() {
  late FakeReceiverTransport t;
  late RememberedPhones remembered;
  late PcController c;

  setUp(() {
    t = FakeReceiverTransport();
    remembered = RememberedPhones(MemoryKeyValueStore());
    c = PcController(
        transport: t, discovery: _Discovery(), remembered: remembered);
  });

  test('connectWithPin uses the pin credential', () async {
    await c.connectWithPin(phone, '123456');
    expect(t.connectCalls.single.credentialId, pinCredentialId);
    expect(t.connectCalls.single.secret, '123456');
  });

  test('remember flag is forwarded and grant is stored', () async {
    await c.connectWithPin(phone, '123456', remember: true);
    expect(t.connectCalls.single.remember, isTrue);
    t.emitGrant(id: 'tok', secret: 'sec');
    await Future<void>.delayed(Duration.zero);
    expect(remembered.lookup('dev-1')!.id, 'tok');
    expect(c.isRemembered(phone), isTrue);
  });

  test('connectRemembered uses the stored token', () async {
    await remembered.save('dev-1', 'tok', 'sec');
    await c.connectRemembered(phone);
    expect(t.connectCalls.single.credentialId, 'tok');
    expect(t.connectCalls.single.secret, 'sec');
  });

  test('auth failure exposes a readable error', () async {
    t.failWith('bad_credentials');
    await c.connectWithPin(phone, '000000');
    expect(c.error, contains('PIN'));
  });

  test('locked_out error mentions waiting', () async {
    t.failWith('locked_out');
    await c.connectWithPin(phone, '000000');
    expect(c.error, contains('Too many'));
  });

  test('rejected remembered token is forgotten', () async {
    await remembered.save('dev-1', 'tok', 'sec');
    t.failWith('bad_credentials');
    await c.connectRemembered(phone);
    expect(c.isRemembered(phone), isFalse);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/pc_controller_test.dart` → FAIL.

- [ ] **Step 3: Implement**

`packages/core/lib/src/testing/fake_receiver.dart`:
```dart
import 'dart:async';

import 'package:flutter/widgets.dart';

import '../discovery.dart';
import '../models.dart';
import '../transport.dart';

class FakeReceiverTransport implements ReceiverTransport {
  final connectCalls =
      <({String credentialId, String secret, bool remember})>[];
  final _state = StreamController<TransportState>.broadcast();
  final _settings = StreamController<void>.broadcast();
  final _rejections = StreamController<String>.broadcast();
  final _grants =
      StreamController<({String id, String secret})>.broadcast();
  String? _failure;
  String? _lastFailure;
  TransportState _current = TransportState.idle;

  /// The next `connect` ends in a failed state with this reason.
  void failWith(String reason) => _failure = reason;
  void emitGrant({required String id, required String secret}) =>
      _grants.add((id: id, secret: secret));

  @override
  Future<void> connect(PhoneEndpoint endpoint,
      {required String credentialId,
      required String secret,
      bool remember = false}) async {
    connectCalls
        .add((credentialId: credentialId, secret: secret, remember: remember));
    if (_failure != null) {
      _lastFailure = _failure;
      _failure = null;
      _current = TransportState.failed;
    } else {
      _lastFailure = null;
      _current = TransportState.connected;
    }
    _state.add(_current);
  }

  @override
  Future<void> disconnect() async {
    _current = TransportState.closed;
    _state.add(_current);
  }

  @override
  Future<void> requestSettings(StreamSettings s) async {}
  @override
  StreamSettings? get effectiveSettings => null;
  @override
  CameraCapabilities? get capabilities => null;
  @override
  Stream<void> get settingsChanges => _settings.stream;
  @override
  Stream<String> get rejections => _rejections.stream;
  @override
  Stream<({String id, String secret})> get trustedGrants => _grants.stream;
  @override
  String? get lastAuthFailure => _lastFailure;
  @override
  Widget buildVideoView({required int quarterTurns}) => const SizedBox();
  @override
  Stream<TransportState> get state => _state.stream;
  @override
  TransportState get currentState => _current;
  @override
  Future<void> dispose() async {}
}
```
Add `export 'src/testing/fake_receiver.dart';` to `testing.dart`.

`apps/pc_app/lib/pc_controller.dart`:
```dart
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

import 'discovery_service.dart';
import 'remembered_phones.dart';

class PcController extends ChangeNotifier {
  PcController({
    required this.transport,
    required DiscoveryService discovery,
    required RememberedPhones remembered,
  })  : _discovery = discovery,
        _remembered = remembered {
    _subs.add(_discovery.phones.listen((p) {
      phones = p;
      notifyListeners();
    }));
    _subs.add(transport.state.listen((s) {
      connection = s;
      if (s == TransportState.failed) _applyFailure();
      notifyListeners();
    }));
    _subs.add(transport.settingsChanges.listen((_) => notifyListeners()));
    _subs.add(transport.rejections.listen((r) {
      error = _describeRejection(r);
      notifyListeners();
    }));
    _subs.add(transport.trustedGrants.listen((g) async {
      final p = _current;
      if (p != null) {
        await _remembered.save(p.deviceId, g.id, g.secret);
        notifyListeners();
      }
    }));
    unawaited(_discovery.start());
  }

  final ReceiverTransport transport;
  final DiscoveryService _discovery;
  final RememberedPhones _remembered;
  final _subs = <StreamSubscription<Object?>>[];

  List<PhoneEndpoint> phones = const [];
  TransportState connection = TransportState.idle;
  String? error;
  PhoneEndpoint? _current;
  bool _usedRemembered = false;

  bool isRemembered(PhoneEndpoint e) => _remembered.lookup(e.deviceId) != null;

  Future<void> connectWithPin(PhoneEndpoint e, String pin,
      {bool remember = false}) async {
    _current = e;
    _usedRemembered = false;
    error = null;
    await transport.connect(e,
        credentialId: pinCredentialId, secret: pin, remember: remember);
  }

  Future<void> connectRemembered(PhoneEndpoint e) async {
    final t = _remembered.lookup(e.deviceId);
    if (t == null) return;
    _current = e;
    _usedRemembered = true;
    error = null;
    await transport.connect(e, credentialId: t.id, secret: t.secret);
  }

  Future<void> disconnect() => transport.disconnect();

  void _applyFailure() {
    switch (transport.lastAuthFailure) {
      case 'locked_out':
        error = 'Too many wrong PINs. Wait a minute and use the new PIN '
            'shown on the phone.';
      case 'busy':
        error = 'The phone is already streaming to another PC.';
      case 'bad_credentials':
        error = 'Wrong PIN.';
        final p = _current;
        if (_usedRemembered && p != null) {
          // Trust was revoked on the phone: forget it and ask for the PIN.
          unawaited(_remembered.forget(p.deviceId));
          error = 'This phone no longer trusts this PC. Enter its PIN.';
        }
      default:
        error = 'Could not connect.';
    }
  }

  String _describeRejection(String reason) => switch (reason) {
        'unsupported_mode' =>
          'The phone camera does not support that mode.',
        _ => 'The phone could not apply that setting.',
      };

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _discovery.stop();
    super.dispose();
  }
}
```
Test check: `bad_credentials` message must contain `PIN` (it does: "Wrong PIN."); the remembered-token message also contains `PIN`; `locked_out` contains `Too many`.

`apps/pc_app/lib/settings_panel.dart`: copy `SettingsPanel` from the phone app verbatim (same imports and class), but change its `onChanged` doc comment to say "sends a request to the phone". The PC app's panel is disabled (`IgnorePointer` + reduced opacity) until `transport.capabilities != null`. (Duplication is intentional: the widget is small, and moving it to `core` would make `core` depend on Material.)

`connect_screen.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

import 'discovery_service.dart';
import 'pc_controller.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key, required this.controller, required this.onConnected});
  final PcController controller;
  final VoidCallback onConnected;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _pin = TextEditingController();
  final _manual = TextEditingController();
  bool _remember = true;
  PhoneEndpoint? _selected;

  PcController get c => widget.controller;

  Future<void> _connect(PhoneEndpoint e, {bool useRemembered = false}) async {
    if (useRemembered) {
      await c.connectRemembered(e);
    } else {
      await c.connectWithPin(e, _pin.text.trim(), remember: _remember);
    }
    if (mounted && c.connection != TransportState.failed) widget.onConnected();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('PCPhoneCam')),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: ListView(children: [
            Text('Phones on your network',
                style: Theme.of(context).textTheme.titleMedium),
            if (c.phones.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Searching… open the phone app and tap '
                    '"Start streaming".'),
              ),
            for (final p in c.phones)
              ListTile(
                selected: _selected == p,
                leading: const Icon(Icons.phone_android),
                title: Text(p.name),
                subtitle: Text('${p.host}:${p.port}'),
                trailing: c.isRemembered(p)
                    ? FilledButton(
                        onPressed: () => _connect(p, useRemembered: true),
                        child: const Text('Connect'))
                    : null,
                onTap: () => setState(() => _selected = p),
              ),
            const Divider(),
            TextField(
              controller: _pin,
              keyboardType: TextInputType.number,
              maxLength: 6,
              decoration: const InputDecoration(labelText: 'PIN from phone'),
            ),
            CheckboxListTile(
              value: _remember,
              onChanged: (v) => setState(() => _remember = v ?? false),
              title: const Text('Remember this PC'),
            ),
            FilledButton(
              onPressed: _selected == null ? null : () => _connect(_selected!),
              child: const Text('Connect with PIN'),
            ),
            const SizedBox(height: 24),
            TextField(
              controller: _manual,
              decoration: const InputDecoration(
                labelText: 'Or enter address (host:port)',
                helperText: 'Use if automatic discovery does not find the phone',
              ),
              onSubmitted: (v) {
                final e = parseManualAddress(v);
                if (e != null) setState(() => _selected = e);
              },
            ),
            if (c.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(c.error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ]),
        ),
      ),
    );
  }
}
```

`viewer_screen.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

import 'pc_controller.dart';
import 'settings_panel.dart';

class ViewerScreen extends StatelessWidget {
  const ViewerScreen({super.key, required this.controller, required this.onClosed});
  final PcController controller;
  final VoidCallback onClosed;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final t = controller.transport;
        final eff = t.effectiveSettings;
        final caps = t.capabilities;
        final turns = eff?.orientation.quarterTurns ?? 0;
        final status = switch (controller.connection) {
          TransportState.reconnecting => 'Reconnecting…',
          TransportState.connected => null,
          TransportState.failed => controller.error ?? 'Connection failed',
          _ => 'Connecting…',
        };
        return Scaffold(
          body: Row(children: [
            Expanded(
              child: Stack(fit: StackFit.expand, children: [
                ColoredBox(
                  color: Colors.black,
                  child: t.buildVideoView(quarterTurns: turns),
                ),
                if (status != null)
                  Center(
                    child: Chip(label: Text(status)),
                  ),
                Positioned(
                  top: 8,
                  left: 8,
                  child: IconButton.filledTonal(
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () async {
                      await controller.disconnect();
                      onClosed();
                    },
                  ),
                ),
              ]),
            ),
            SizedBox(
              width: 280,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: (eff != null && caps != null)
                    ? SettingsPanel(
                        settings: eff,
                        caps: caps,
                        onChanged: t.requestSettings,
                      )
                    : const Text('Waiting for the phone…'),
              ),
            ),
          ]),
        );
      },
    );
  }
}
```

`main.dart`:
```dart
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pcphonecam_core/webrtc.dart';
import 'package:pc_app/connect_screen.dart';
import 'package:pc_app/discovery_service.dart';
import 'package:pc_app/file_store.dart';
import 'package:pc_app/pc_controller.dart';
import 'package:pc_app/remembered_phones.dart';
import 'package:pc_app/viewer_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = await getApplicationSupportDirectory();
  final store = JsonFileStore(File('${dir.path}/pcphonecam.json'));
  final controller = PcController(
    transport: WebRtcReceiverTransport(),
    discovery: MdnsDiscoveryService(),
    remembered: RememberedPhones(store),
  );
  runApp(_App(controller: controller));
}

class _App extends StatefulWidget {
  const _App({required this.controller});
  final PcController controller;
  @override
  State<_App> createState() => _AppState();
}

class _AppState extends State<_App> {
  bool _viewing = false;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PCPhoneCam',
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      darkTheme: ThemeData(
          colorSchemeSeed: Colors.indigo,
          brightness: Brightness.dark,
          useMaterial3: true),
      home: _viewing
          ? ViewerScreen(
              controller: widget.controller,
              onClosed: () => setState(() => _viewing = false))
          : ConnectScreen(
              controller: widget.controller,
              onConnected: () => setState(() => _viewing = true)),
    );
  }
}
```
Note: `import 'package:pc_app/...'` style is used because the app package is named `pc_app`.

- [ ] **Step 4: Run tests**

Run: `flutter test` in `apps/pc_app` → PASS; `flutter analyze` in both apps → clean.

- [ ] **Step 5: Commit**

```bash
git add packages/core apps/pc_app
git commit -m "feat(pc): controller, connect and viewer screens"
```

---

### Task 14: Release automation and README

**Files:**
- Create: `.github/workflows/release.yml`, `.github/workflows/ci.yml`
- Modify: `README.md`

**Interfaces:**
- Produces: on tag `v*`, a GitHub Release with `pcphonecam-android.apk`, `pcphonecam-windows.zip`, `pcphonecam-linux.tar.gz`.

- [ ] **Step 1: Write CI workflow**

`.github/workflows/ci.yml`:
```yaml
name: CI
on:
  push:
    branches: [main]
  pull_request:
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with:
          channel: stable
          cache: true
      - run: flutter pub get
      - run: flutter analyze
        working-directory: packages/core
      - run: flutter test
        working-directory: packages/core
      - run: flutter test
        working-directory: apps/phone_app
      - run: flutter test
        working-directory: apps/pc_app
```

- [ ] **Step 2: Write release workflow**

`.github/workflows/release.yml`:
```yaml
name: Release
on:
  push:
    tags: ['v*']
permissions:
  contents: write
jobs:
  android:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: '17'
      - uses: subosito/flutter-action@v2
        with:
          channel: stable
          cache: true
      - run: flutter pub get
      - run: flutter build apk --release
        working-directory: apps/phone_app
      - run: cp apps/phone_app/build/app/outputs/flutter-apk/app-release.apk pcphonecam-android.apk
      - uses: softprops/action-gh-release@v2
        with:
          files: pcphonecam-android.apk

  windows:
    runs-on: windows-latest
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with:
          channel: stable
          cache: true
      - run: flutter pub get
      - run: flutter build windows --release
        working-directory: apps/pc_app
      - run: Compress-Archive -Path apps/pc_app/build/windows/x64/runner/Release/* -DestinationPath pcphonecam-windows.zip
        shell: pwsh
      - uses: softprops/action-gh-release@v2
        with:
          files: pcphonecam-windows.zip

  linux:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Linux build dependencies
        run: |
          sudo apt-get update
          sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libstdc++-12-dev
      - uses: subosito/flutter-action@v2
        with:
          channel: stable
          cache: true
      - run: flutter pub get
      - run: flutter build linux --release
        working-directory: apps/pc_app
      - run: tar -czf pcphonecam-linux.tar.gz -C apps/pc_app/build/linux/x64/release/bundle .
      - uses: softprops/action-gh-release@v2
        with:
          files: pcphonecam-linux.tar.gz
```
The APK is signed with Flutter's default debug key (installable, not Play-Store-ready); the README says so.

- [ ] **Step 3: Write README**

Sections: what it is; how it works in 4 lines; **Install** (Android: download APK from Releases, allow "install unknown apps"; Windows: unzip, run `pc_app.exe`, SmartScreen "unknown publisher" is expected because the app is unsigned, choose "More info → Run anyway"; Linux: `tar -xzf`, run `./pc_app`); **Use** (start streaming on phone → PIN → PC connects); **Security** (PIN via SRP, DTLS-SRTP, lockout, remember-this-PC and revoke); **Known limits** (Wi-Fi/LAN only in v1; maximum resolution/FPS depend on what Android's Camera2 exposes and WebRTC delivers; virtual camera planned); **Build from source**; **License** MIT.

- [ ] **Step 4: Verify YAML**

Run: `git diff --stat` and open both workflow files; confirm no tabs. (Full verification happens when the first tag is pushed — see Task 15.)

- [ ] **Step 5: Commit**

```bash
git add .github README.md
git commit -m "ci: test workflow and tag-triggered release builds; README"
```

---

### Task 15: Hardware verification checklist and first release

**Files:**
- Create: `docs/hardware-checklist.md`

**Interfaces:**
- Consumes: the working apps from Tasks 11 and 13.

WebRTC, Camera2, mDNS, and desktop rendering cannot be exercised by unit tests. This task is a real-device pass; record results in the file and fix defects as new tasks.

- [ ] **Step 1: Create the checklist file**

`docs/hardware-checklist.md`:
```markdown
# Hardware verification (v1)

Phone: ______ (Android __)   PC: Windows __ / Linux __   Wi-Fi: ______

## Connection and security
- [ ] Phone app shows a 6-digit PIN; PC lists the phone within ~10 s
- [ ] Manual `host:port` works when discovery is blocked
- [ ] Correct PIN → video + audio on PC
- [ ] Wrong PIN → "Wrong PIN."; after 5 wrong → "Too many…", phone PIN changes
- [ ] "Remember this PC" → next connect needs no PIN; revoke on phone → PIN asked again
- [ ] Second PC while streaming → "already streaming"
- [ ] Wireshark/tcpdump on LAN: payload is not readable video; PIN never appears

## Quality and settings (record what the phone actually delivers)
- [ ] 1080p30  measured fps ___ latency ___ ms
- [ ] 1080p60  measured fps ___ latency ___ ms
- [ ] 4K30     measured fps ___ latency ___ ms
- [ ] 4K60     measured fps ___ latency ___ ms
- [ ] Highest mode listed in the phone's dropdown: ______ (4K120? 8K24?)
- [ ] Mode change from PC applies; unsupported mode is rejected with a message
- [ ] Front/back switch from phone and from PC
- [ ] All four orientations display upright on the PC (portrait, landscape, reverse of each); note if the viewer also needs the phone physically rotated
- [ ] Audio toggle on/off from settings

## Resilience
- [ ] Phone Wi-Fi off/on mid-stream → PC shows "Reconnecting…" then resumes
- [ ] Screen off / app backgrounded → stream continues (foreground notification visible)
- [ ] Incoming phone call → camera error is shown, no crash
- [ ] Closing the PC window and reopening → discovery works again

## Install
- [ ] APK installs via "unknown apps"
- [ ] Windows ZIP runs without installer
- [ ] Linux tar.gz runs on a clean machine (note missing libs)
```

- [ ] **Step 2: Run the checklist and fix defects**

Run both apps on real hardware (`flutter run -d <phone>` in `apps/phone_app`; `flutter run -d windows` in `apps/pc_app`), tick items, and note results. Anything that fails becomes a bug fix with its own test where possible. Record, in particular, the real maximum mode the phone delivers: if 4K120/8K24 are not achievable through WebRTC, that is the evidence for starting the HighPerf backend spec.

- [ ] **Step 3: Tag and verify the release pipeline**

```bash
git add docs/hardware-checklist.md
git commit -m "docs: hardware verification checklist"
git tag v0.1.0
git push origin main --tags
```
(Requires the GitHub remote: `gh repo create pcphonecam --public --source . --remote origin` first, with the user's confirmation.) Expected: the Release workflow produces three assets on the v0.1.0 release page.

---

## Self-review

**Spec coverage**
- Video + audio over Wi-Fi via WebRTC → Tasks 8, 11, 13. Auto discovery → Tasks 10, 12. PIN + encryption → Tasks 3–5, 8. Remember this PC → Tasks 4, 8, 13. Settings from both sides → Tasks 8, 11, 13. Supported-modes-only → Tasks 1, 9, 11. Foreground service → Task 10. Reconnect → Tasks 7, 8. Quality step-down: WebRTC's built-in bandwidth adaptation plus `MAINTAIN_FRAMERATE` degradation preference (Task 8); the "UI shows a hint" part is not implemented in v1 beyond the reconnecting/status chip — **gap, accepted**: add a hint if the hardware pass shows downscaling is visible. Distribution → Task 14. Manual address: added as discovery fallback (not in spec; small and removes a hard blocker when multicast is blocked).
- Spec's "Transport" is realised as three interfaces (`Transport`, `SenderTransport`, `ReceiverTransport`) because the two roles have different operations; the spec text should be adjusted to say this.
- Spec open point (PAKE scheme, PIN length) is resolved: SRP-6a, 6 digits, 5 attempts, 60 s lockout + rotation.

**Placeholders:** none intended; Task 14 README is described by section list because prose has no failure mode. API names in `flutter_webrtc`/`nsd`/`flutter_foreground_task` are the likeliest to need small adjustments against the installed versions; each such step says exactly which behavior to preserve.

**Type consistency:** `StreamSettings`, `CameraCapabilities`, `Message` subclasses, `pinCredentialId`, `AttemptGuard`, `SrpVerifier`, `TransportState`, `PhoneEndpoint` names are used identically across tasks.
