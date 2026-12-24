# PCPhoneCam

PCPhoneCam turns an Android phone into a webcam for your PC. A phone app streams the camera (and microphone) over your local network to a receiver app on Windows or Linux. Everything is open source (MIT) and built with Flutter.

## How it works

1. The phone app shows a 6-digit PIN. After you tap "Start streaming" it listens and advertises itself on the LAN, and waits for a PC.
2. The PC app finds the phone on the LAN (mDNS) or you type its `host:port`.
3. You enter the PIN; both sides authenticate with SRP (the PIN itself is never sent).
4. Video and audio flow over WebRTC, encrypted with DTLS-SRTP.

## What works in v1

- Video and audio from an Android phone to a Windows or Linux PC over Wi-Fi / LAN (WebRTC). The picture is shown as soon as it arrives and does not wait for the sound, so the sound can lag slightly behind it (roughly 0.2 s over a wireless network).
- Every start and every camera switch begins at the full quality of the chosen resolution. If the network is too slow for that, the phone lowers the data rate and then the picture size by itself after a few seconds.
- Automatic discovery via mDNS, or manual `host:port` entry.
- 6-digit PIN with SRP key exchange, lockout after failed attempts, and PIN rotation.
- Media encrypted with DTLS-SRTP.
- "Remember this PC": the PC reconnects without the PIN; the phone lists trusted PCs by the PC's computer name and can revoke them.
- The PC lists phones by the name set under Android Settings > About phone.
- Settings controllable from the phone and from the PC: resolution, frame rate, front/back camera, orientation, audio on/off. Set Orientation to how the phone is mounted: Portrait (upright), Landscape (on its side with the right side up, which is where the buttons usually are) or the reverse of either; the PC turns the picture upright. The picture does not turn by itself when the phone's screen rotates. Only modes that the phone's camera and its H.264 video encoder support are offered, up to the pixel rate of 4K at 30 fps: a PC decodes the video on a single CPU core, and anything beyond that (4K60, 12 MP photo sizes) piles up as seconds of delay. If the picture lags in 4K on a slower PC, choose 1080p. Switching the camera keeps the resolution, or takes the closest one with the same shape.

## Not yet

- USB / wired mode.
- A virtual camera. The PC app currently shows a viewer window; you can capture that window in OBS, but PCPhoneCam does not yet appear as a webcam device in OBS, Zoom, etc.
- iOS.
- Camera controls such as zoom, focus, flash and ISO.
- A high-performance transport for very high resolutions / frame rates (4K60, 4K120, 8K). This needs video decoding on the PC's graphics card. Maximum quality also depends on what Android's Camera2 exposes and what WebRTC delivers.
- Secure storage of the "remember this PC" token (see Security notes).
- Fullscreen toggle in the PC viewer.
- An automatic "quality was reduced" hint when the phone lowers the stream quality.

## Install

Download the files from the project's GitHub Releases page.

**Android** (`pcphonecam-android.apk`): allow "install unknown apps" for your browser or file manager, then open the APK. Releases published by the project are signed with the project's release key (see Releasing). A debug-signed build (for example one you built yourself without a keystore) and a release-signed build cannot update each other: Android refuses the update, so uninstall the old app first.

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
- The PIN is short; the lockout protects it from guessing, but the lockout is global (shared across all clients), so a hostile device on the network can lock you out. The lockout lasts 60 seconds the first time and doubles with every further lockout until the next successful PIN login (120 s, 240 s, ... up to 1 hour); the PIN rotates each time it triggers.
- The PIN is verified with SRP and is never transmitted. Media is encrypted with DTLS-SRTP.
- The remembered-PC token is stored in a local file, not an OS keystore. On Linux the file has owner-only permissions; on Windows it relies on your user profile's default permissions.
- The app has not had an independent security audit.

### Known limitations

- The lockout is global, so anyone on the LAN can deliberately trigger it and keep legitimate users out of the PIN login (denial of service). Trusted PCs that were remembered earlier are not affected.
- The phone accepts one session at a time. A host on the LAN can occupy that single slot briefly (until its handshake fails or times out after about 15 s) and make other PCs see "busy".
- The phone's stable device id and its name (Settings > About phone, which often contains the owner's name) are published via mDNS, so they are visible to everyone on the LAN and can be used to recognise the phone across networks. Names received over the network are stripped of control and text-direction characters before they are shown.
- Unauthenticated sockets are capped (8 at once) and message size and compression are restricted, but the phone still answers any host on the LAN until you press Stop.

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

# test with a real camera and the native Android code, on an emulator
# (removes the app and its data from the device afterwards)
cd apps/phone_app && flutter test integration_test -d <device id>
```

Unit tests cannot see the native Android side. Run the emulator test after changing capture code or updating `flutter_webrtc`: it checks that frames arrive unrotated and in the requested size, also after a camera change, a screen rotation and a restart.

Release builds: `flutter build apk --release` (phone_app), `flutter build windows --release` or `flutter build linux --release` (pc_app). Pushing a `v*` tag runs `.github/workflows/release.yml` (see Releasing).

## Releasing

A release is created by pushing a tag that starts with `v` (for example `v1.0.0`). The workflow runs the tests, creates a draft GitHub Release, builds the Android APK, the Windows ZIP and the Linux tarball, uploads them together with `SHA256SUMS.txt`, and then publishes the release.

The APK of a final release (a tag without `-`) must be signed with your own release key:

1. Create a keystore once and keep it safe (losing it means users cannot update):

   ```
   keytool -genkeypair -v -keystore pcphonecam-release.jks -alias pcphonecam \
     -keyalg RSA -keysize 4096 -validity 10000
   ```

2. Encode it as base64 (`base64 -w0 pcphonecam-release.jks` on Linux, `[Convert]::ToBase64String([IO.File]::ReadAllBytes("pcphonecam-release.jks"))` in PowerShell).
3. In the GitHub repository under Settings > Secrets and variables > Actions add these secrets:
   - `ANDROID_KEYSTORE_BASE64` (the base64 text)
   - `ANDROID_KEYSTORE_PASSWORD`
   - `ANDROID_KEY_ALIAS` (`pcphonecam` in the example)
   - `ANDROID_KEY_PASSWORD`
4. Push the tag. A final release fails with a clear error naming any of the four secrets that is missing; pre-releases (tags containing `-`, e.g. `v1.0.0-rc1`) fall back to the debug key with a warning.

For local release builds create `apps/phone_app/android/key.properties` (git-ignored) with `storeFile`, `storePassword`, `keyAlias` and `keyPassword`, or set the environment variables `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`. Without them Gradle prints a warning and signs with the debug key.

Unsigned or debug-signed builds cannot update each other, nor a release-signed build: Android will not install an update signed with a different key. Verify downloads against `SHA256SUMS.txt`.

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
