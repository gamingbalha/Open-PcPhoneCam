# Hardware verification (v1)

Phone: ______ (Android __)   PC: Windows 11 (Ethernet) / Linux __   Wi-Fi: ______

Fourth pass 2026-12-23 (Windows, real phone): all orientations upright with both cameras ✓. Delay of several seconds after switching the camera: the switch jumped to the camera's largest size (4080x3060 at 30 fps, judging by the data rate in the PC app's log), which one CPU core cannot decode in time, so pictures queued up on the PC. Fixed: the switch keeps the resolution, and nothing above 4K30 is offered. Measured in the real PC app on a Ryzen 9 5950X with a simulated phone: age of a decoded picture 1.4 s and rising before, 51 ms at most after. The second pass had listed the 12 MP sizes as fixed, but its filter let them through on phones whose encoder accepts them. Still to confirm on the phone.

Third pass 2026-12-23 (Windows): the picture turned with the phone's screen, and a new resolution was ignored while streaming (label changed, picture did not). Both existed in the second pass although it was ticked as working: the native hook asked the wrong plugin instance and its error was hidden. Fixed and checked on an Android 16 emulator with a real picture in all four directions. Still to confirm on the phone.

Second pass 2026-12-10 (Windows): fixed swapped portrait/landscape, black or stretched picture after connect/reconnect, resolution setting ignored (always 720p), photo-only sizes (12 MP) offered and lagging. Device names shown on both sides ✓. Phone UI rotates freely (it did still turn the picture, see third pass).

First pass 2026-12-07 (Windows). Fixed during the pass: PC app froze ~3 s every ~30 s and could not discover the phone (mDNS joined link-local/Wi-Fi Direct adapters).

## Connection and security
- [x] Phone app shows a 6-digit PIN; PC lists the phone within ~10 s
- [ ] Manual `host:port` works when discovery is blocked (use the address the phone shows while streaming)
- [x] Correct PIN → video + audio on PC
- [ ] Wrong PIN → "Wrong PIN."; after 5 wrong → "Too many…", phone PIN changes  _(wrong PIN rejected ✓; 5-attempt lockout not yet tested)_
- [ ] Lockout escalates: first lockout 60 s, next 120 s, then 240 s; a correct PIN afterwards resets it to 60 s
- [ ] "Remember this PC" → next connect needs no PIN; revoke on phone → PIN asked again  _(remember ✓; revoke not yet tested)_
- [ ] Revoking a trusted PC while it is streaming ends its live stream immediately
- [ ] Second PC refused with "already streaming" (busy) while the first is streaming
- [ ] Wireshark/tcpdump on LAN: payload is not readable video; PIN never appears

## Quality and settings (record what the phone actually delivers)
- [ ] 1080p30  measured fps ___ latency ___ ms
- [ ] 1080p60  measured fps ___ latency ___ ms
- [ ] 4K30     measured fps ___ latency ___ ms
- [ ] Highest mode listed in the phone's dropdown: ______ (at most 4K30; 4K60 and 12 MP overload the PC's decoder)
- [ ] Mode change from PC applies; unsupported mode is rejected with a message  _(a change during a stream really reaches the camera since 2026-12-23, checked on an emulator, confirm on the phone; rejection not yet tested)_
- [ ] Front/back switch from phone and from PC keeps the resolution and adds no delay  _(front camera works ✓; fixed 2026-12-23, confirm on the phone from both sides)_
- [x] All four orientations display upright on the PC (portrait, landscape, reverse of each), with both cameras  _(real phone, 2026-12-23)_
- [ ] Audio toggle on → off → on works
- [ ] Settings change from PC while another is in flight does not leak the camera (Camera in use indicator goes off after stop)

## Permissions and camera errors
- [ ] Microphone permission denied → streaming starts without audio, a notice is shown and the audio switch is disabled
- [ ] Camera permission denied → streaming does not start and says why
- [ ] Camera held by another app → clear message on both sides (phone: "Camera unavailable…", PC: "The phone could not open its camera…")

## Resilience
- [ ] Phone Wi-Fi off/on mid-stream → PC shows "Reconnecting…" then resumes
- [ ] Screen off / app backgrounded → stream continues (foreground notification visible)
- [ ] Incoming phone call → camera error is shown, no crash
- [ ] Closing the PC window and reopening → discovery works again

## Install
- [ ] APK installs via "unknown apps"; the app is listed as "PCPhoneCam" in Android settings
- [ ] Windows ZIP runs without installer; window title is "PCPhoneCam"
- [ ] Linux tar.gz runs on a clean machine (note missing libs)
