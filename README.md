# PCPhoneCam

PCPhoneCam turns an Android phone into a webcam for your PC. A phone app streams the camera (and microphone) over your local network to a receiver app on Windows or Linux. Everything is open source (MIT) and built with Flutter.

## How it works

1. The phone app shows a 6-digit PIN. After you tap "Start streaming" it listens and advertises itself on the LAN, and waits for a PC.
2. The PC app finds the phone on the LAN (mDNS) or you type its `host:port`.
3. You enter the PIN; both sides authenticate with SRP (the PIN itself is never sent).
4. Video and audio flow over WebRTC, encrypted with DTLS-SRTP.

## What works in v1

- Video and audio from an Android phone to a Windows or Linux PC over Wi-Fi / LAN (WebRTC).
- Automatic discovery via mDNS, or manual `host:port` entry.
- 6-digit PIN with SRP key exchange, lockout after failed attempts, and PIN rotation.
- Media encrypted with DTLS-SRTP.
- "Remember this PC": the PC reconnects without the PIN; the phone lists trusted PCs and can revoke them.
- Settings controllable from the phone and from the PC: resolution, frame rate, front/back camera, four orientations, audio on/off. Only modes that the phone's camera reports are offered.

## Not yet

- USB / wired mode.
- A virtual camera. The PC app currently shows a viewer window; you can capture that window in OBS, but PCPhoneCam does not yet appear as a webcam device in OBS, Zoom, etc.
- iOS.
- Camera controls such as zoom, focus, flash and ISO.
- A high-performance transport for very high resolutions / frame rates (4K120, 8K). Maximum quality depends on what Android's Camera2 exposes and what WebRTC delivers.
- Secure storage of the "remember this PC" token (see Security notes).

## Install

Download the files from the project's GitHub Releases page.

**Android** (`pcphonecam-android.apk`): allow "install unknown apps" for your browser or file manager, then open the APK. The release APK is signed with Flutter's default debug key, so it installs fine but is not Play-Store-ready and is not signed by a trusted publisher.

**Windows** (`pcphonecam-windows.zip`): unzip, run `pc_app.exe`. The app is unsigned, so SmartScreen shows an "unknown publisher" warning; choose "More info" then "Run anyway". Windows Firewall may prompt on first start; allow access on private networks.

**Linux** (`pcphonecam-linux.tar.gz`): extract and run:

```
mkdir pcphonecam && tar -xzf pcphonecam-linux.tar.gz -C pcphonecam
./pcphonecam/pc_app
```

GTK 3 must be installed.

## Use

1. Put the phone and PC on the same Wi-Fi / LAN.
2. On the phone, open PCPhoneCam and tap "Start streaming". Note the PIN. While streaming, the phone also shows its address (`Address: <ip>:<port>`); you only need it if the PC does not find the phone automatically.
3. On the PC, pick the phone from the list (or enter `host:port`) and type the PIN.
4. Change camera settings from either side. Revoke remembered PCs under "Trusted PCs" on the phone.

## Security notes

- LAN only. The phone listens on all IPv4 interfaces while streaming, so only stream on networks you trust.
- The PIN is short; the lockout protects it from guessing, but the lockout is global (shared across all clients), so a hostile device on the network can lock you out (the lockout lasts 60 seconds by default, and the PIN rotates when it triggers).
- The PIN is verified with SRP and is never transmitted. Media is encrypted with DTLS-SRTP.
- The remembered-PC token is stored in a local file, not an OS keystore. On Linux the file has owner-only permissions; on Windows it relies on your user profile's default permissions.
- The app has not had an independent security audit.

## Build from source

Requirements: Flutter (stable channel). For the phone app: Android SDK and NDK (the Gradle build installs the required NDK/CMake if SDK licenses are accepted) and JDK 17. For Windows: Visual Studio with the "Desktop development with C++" workload, which includes the Windows 10/11 SDK. For Linux: `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libstdc++-12-dev`.

```
git clone <repo-url>
cd PCPhoneCam
flutter pub get            # once, at the repo root (Dart workspace)

# phone app (Android device or emulator)
cd apps/phone_app && flutter run

# PC app
cd apps/pc_app && flutter run -d windows    # or: -d linux

# tests (run in each of packages/core, apps/phone_app, apps/pc_app)
flutter test
```

Release builds: `flutter build apk --release` (phone_app), `flutter build windows --release` or `flutter build linux --release` (pc_app). Pushing a `v*` tag runs `.github/workflows/release.yml` and attaches the builds to a GitHub Release.

Layout: `packages/core` (protocol, signaling, auth, WebRTC session), `apps/phone_app`, `apps/pc_app`.

## Troubleshooting

- **Phone not found:** both devices must be on the same network. Many routers and guest/public Wi-Fi networks enable AP/client isolation, which blocks mDNS and direct connections. Use a different network or a hotspot.
- **Manual `host:port`:** while streaming, the phone shows `Address: <ip>:<port>` below the Start/Stop button. Type exactly that into the PC's address field and press Enter. Remembering a PC needs automatic discovery, so the "Remember this PC" option is disabled for manual addresses.
- **Android permission denied:** PCPhoneCam needs the camera, microphone and notification permissions (the notification keeps streaming alive in the background). If you denied one, streaming will not start or has no audio; enable it under Android Settings > Apps > PCPhoneCam > Permissions.
- **Linux firewall (ufw) blocks discovery or the stream:** mDNS uses UDP 5353 and WebRTC uses dynamic UDP ports. Allow the PC app through the firewall (for example `sudo ufw allow 5353/udp` and allow the LAN subnet), or use manual `host:port` and check that the stream connects.
- **Windows: app does not start on a clean install (missing VCRUNTIME / MSVCP DLL):** install the "Microsoft Visual C++ Redistributable (x64)" from Microsoft, then start the app again.
- **Stream stops after a while on the phone:** Android battery optimisation can stop background apps. Set PCPhoneCam to "Unrestricted" under Settings > Apps > PCPhoneCam > Battery, and keep the foreground notification visible.
- **Windows SmartScreen warning:** expected, the app is unsigned (see Install).
- **Windows Firewall prompt:** allow the app on private networks so discovery and the stream work.
- **PIN rejected / locked out:** wait for the lockout to expire, then use the PIN currently shown on the phone.

## License

MIT, see [LICENSE](LICENSE).
