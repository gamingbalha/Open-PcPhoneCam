# Hardware verification (v1)

Phone: ______ (Android __)   PC: Windows __ / Linux __   Wi-Fi: ______

## Connection and security
- [ ] Phone app shows a 6-digit PIN; PC lists the phone within ~10 s
- [ ] Manual `host:port` works when discovery is blocked
- [ ] Correct PIN → video + audio on PC
- [ ] Wrong PIN → "Wrong PIN."; after 5 wrong → "Too many…", phone PIN changes
- [ ] "Remember this PC" → next connect needs no PIN; revoke on phone → PIN asked again
- [ ] Second PC while streaming → "already streaming"
- [ ] Second PC refused with busy while the first is streaming
- [ ] Phone shows its IP:port while streaming and manual entry on the PC works with it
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
- [ ] Audio toggle off->on re-enables audio
- [ ] Settings change from PC while another is in flight does not leak the camera (Camera in use indicator goes off after stop)

## Resilience
- [ ] Phone Wi-Fi off/on mid-stream → PC shows "Reconnecting…" then resumes
- [ ] Screen off / app backgrounded → stream continues (foreground notification visible)
- [ ] Incoming phone call → camera error is shown, no crash
- [ ] Closing the PC window and reopening → discovery works again
- [ ] Reconnect after Wi-Fi drop re-establishes the stream

## Install
- [ ] APK installs via "unknown apps"
- [ ] Windows ZIP runs without installer
- [ ] Linux tar.gz runs on a clean machine (note missing libs)
- [ ] Windows: ZIP build runs; Linux: tar.gz runs on a clean machine
