import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../auth/pin_service.dart';
import '../auth/trusted_store.dart';
import '../bitrate.dart';
import '../crypto/srp.dart';
import '../discovery.dart';
import '../messages.dart';
import '../models.dart';
import '../signaling/busy_gate.dart';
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
    this.prepareVideoTrack,
    StreamSettings initial = StreamSettings.defaults,
  }) : _settings = initial;

  final PinService pin;
  final TrustedStore trusted;
  final Future<CameraCapabilities> Function() loadCapabilities;

  /// Platform hook run on every new camera track (by track id) before it is
  /// sent; Android uses it to send frames unrotated. Best effort.
  final Future<void> Function(String trackId)? prepareVideoTrack;

  late final SignalingServer _server = SignalingServer(onChannel: _serve);
  final _state = StreamController<TransportState>.broadcast();
  final _settingsChanges = StreamController<StreamSettings>.broadcast();
  final _sessionErrors = StreamController<String>.broadcast();
  String? _lastSessionError;
  bool _mediaUp = false;
  TransportState _current = TransportState.idle;
  StreamSettings _settings;
  CameraCapabilities _caps = CameraCapabilities({});

  final _gate = BusyGate();
  // Per session; completed by _teardown so the gate stays busy until the
  // peer connection ends, not just until signaling finishes.
  Completer<void>? _sessionEnded;
  bool _closed = false;
  RTCPeerConnection? _pc;
  MediaStream? _media; // video capture (camera)
  MediaStream? _audioMedia; // microphone capture, null while audio is off
  RTCRtpSender? _videoSender;
  RTCRtpSender? _audioSender;
  Timer? _fullRate; // running while pictures (re)start, see _applyEncoding
  final _remember = RememberGate();
  Future<void> _tail = Future<void>.value();
  RTCDataChannel? _control;
  MessageChannel? _channel;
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
  @override
  String? get lastSessionError => _lastSessionError;
  @override
  Stream<String> get sessionErrors => _sessionErrors.stream;

  void _set(TransportState s) {
    _current = s;
    if (!_state.isClosed) _state.add(s);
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
    // SignalingServer.stop() does not close upgraded sockets; do it here.
    final ch = _channel;
    _channel = null;
    try {
      await ch?.close();
    } catch (_) {}
    await _teardown();
    await _server.stop();
    _set(TransportState.closed);
  }

  @override
  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    await stop();
    await _state.close();
    await _settingsChanges.close();
    await _sessionErrors.close();
  }

  @override
  Future<void> endSessionFor(String credentialId) async {
    if (_credentialId != credentialId) return;
    final ch = _channel;
    try {
      await ch?.close();
    } catch (_) {}
    await _teardown();
    if (_current != TransportState.closed) _set(TransportState.idle);
  }

  /// The gate wraps the whole session (PIN handshake included): a second
  /// client is refused without touching any session field.
  Future<void> _serve(MessageChannel ch) => _gate.run(ch, () async {
        final ended = Completer<void>();
        _sessionEnded = ended;
        _channel = ch;
        _lastSessionError = null;
        Timer? watchdog;
        try {
          _set(TransportState.authenticating);
          final auth = await runServerHandshake(
            ch,
            // Same verifier instance per credential until rotation.
            lookup: (id) =>
                id == pinCredentialId ? pin.verifier : trusted.lookup(id),
            guard: pin,
          );
          _key = auth.sessionKey;
          _credentialId = auth.credentialId;
          if (!identical(_channel, ch)) throw StateError('stopped');
          _set(TransportState.connecting);
          await _negotiate(ch, ended)
              .timeout(sessionSetupTimeout, onTimeout: () {
            throw TimeoutException('session setup');
          });
          if (!identical(_channel, ch)) throw StateError('stopped');
          _set(TransportState.connected);
          // Signaling is done; the media connection must come up in time or
          // the session is torn down and the gate freed.
          watchdog = Timer(sessionSetupTimeout, () {
            if (!_mediaUp && identical(_sessionEnded, ended)) {
              unawaited(_teardown().then((_) {
                if (identical(_channel, ch) &&
                    _current != TransportState.closed) {
                  _set(TransportState.idle);
                }
              }, onError: (Object _) {}));
            }
          });
          // Signaling is done; free the socket but keep the gate busy until
          // the media session ends (_teardown completes `ended`).
          try {
            await ch.close();
          } catch (_) {}
          await ended.future;
        } catch (e) {
          final reason = sessionFailureReason(e);
          if (reason != null && identical(_channel, ch)) {
            _lastSessionError = reason;
            if (!_sessionErrors.isClosed) _sessionErrors.add(reason);
            try {
              ch.send(AuthFail(reason));
            } catch (_) {}
          }
          try {
            await _teardown();
          } catch (_) {}
          // A late failure must not overwrite `closed` after stop()/dispose().
          if (identical(_channel, ch)) _set(TransportState.idle);
        } finally {
          watchdog?.cancel();
          if (identical(_channel, ch)) _channel = null;
          if (identical(_sessionEnded, ended)) _sessionEnded = null;
          if (!ended.isCompleted) ended.complete();
          try {
            await ch.close();
          } catch (_) {}
        }
      });

  Future<void> _negotiate(MessageChannel ch, Completer<void> ended) async {
    // The session may be torn down (setup timeout, revoke, stop) while we are
    // awaiting; never leave resources behind in that case.
    bool current() => identical(_sessionEnded, ended) && !ended.isCompleted;
    final key = _key!;
    await _openMedia(current);
    final pc = await createPeerConnection({
      'sdpSemantics': 'unified-plan',
      'iceServers': <Map<String, Object?>>[],
    });
    if (!current()) {
      try {
        await pc.close();
      } catch (_) {}
      throw StateError('session ended');
    }
    _pc = pc;

    // Always negotiate both m-lines so audio can be toggled later without
    // renegotiation. Senders are kept by kind (sender.track goes null after
    // replaceTrack(null)).
    final stream = _media!;
    final vt = await pc.addTransceiver(
        track: stream.getVideoTracks().first,
        kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
        init: RTCRtpTransceiverInit(
            direction: TransceiverDirection.SendOnly, streams: [stream]));
    _videoSender = vt.sender;
    await _applyEncoding(_settings);
    final audioTracks = _audioMedia?.getAudioTracks() ?? <MediaStreamTrack>[];
    // Deliberately in no stream: WebRTC keeps tracks of the same stream in
    // sync by holding the picture back until the slower sound is there.
    final audioInit =
        RTCRtpTransceiverInit(direction: TransceiverDirection.SendOnly);
    // With audio off the m-line still exists (kind only, no track).
    final at = audioTracks.isEmpty
        ? await pc.addTransceiver(
            kind: RTCRtpMediaType.RTCRtpMediaTypeAudio, init: audioInit)
        : await pc.addTransceiver(
            track: audioTracks.first,
            kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
            init: audioInit);
    _audioSender = at.sender;
    final control = await pc.createDataChannel(
        'control', RTCDataChannelInit()..ordered = true);
    _control = control;
    control.onMessage = (m) => unawaited(_onControlMessage(m));
    control.onDataChannelState = (s) {
      if (s == RTCDataChannelState.RTCDataChannelOpen) _sendState();
    };
    pc.onConnectionState = (s) {
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected &&
          identical(_pc, pc)) {
        _mediaUp = true;
        unawaited(_serial(() => _applyEncoding(_settings)));
      }
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          s == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
          s == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        // Ignore events from a peer connection that is no longer current.
        if (!identical(_pc, pc)) return;
        _mediaUp = false;
        void idle() {
          if (_current != TransportState.closed) _set(TransportState.idle);
        }

        unawaited(_teardown().then((_) => idle(), onError: (Object _) => idle()));
      }
    };

    final offer = await pc.createOffer();
    await pc.setLocalDescription(offer);
    await _waitIceComplete(pc);
    final local = (await pc.getLocalDescription())!;
    ch.send(Offer(local.sdp!, offerMac(key, local.sdp!)));

    final reply = await ch.receive();
    if (reply is! Answer || !macEquals(reply.mac, answerMac(key, reply.sdp))) {
      throw ProtocolException('bad answer');
    }
    await pc.setRemoteDescription(RTCSessionDescription(reply.sdp, 'answer'));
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

  Future<MediaStream> _getUserMedia(Map<String, dynamic> constraints) async {
    try {
      return await withDeadline(
          navigator.mediaDevices.getUserMedia(constraints),
          getUserMediaTimeout,
          () => CameraUnavailableException('getUserMedia timed out'));
    } on CameraUnavailableException {
      rethrow;
    } catch (e) {
      throw CameraUnavailableException('$e');
    }
  }

  Future<MediaStream> _captureVideo(StreamSettings s) async {
    final m = await _getUserMedia({
      'audio': false,
      'video': {
        'facingMode': s.camera == CameraFacing.front ? 'user' : 'environment',
        // Plain numbers: flutter_webrtc's Android code ignores {'ideal': n}
        // (it looks up "ideal" in the wrong map) and falls back to 720p30.
        'width': s.width,
        'height': s.height,
        'frameRate': s.fps,
      },
    });
    final hook = prepareVideoTrack;
    if (hook != null) {
      for (final t in m.getVideoTracks()) {
        final id = t.id;
        if (id == null) continue;
        try {
          await hook(id);
        } catch (e) {
          // Keep streaming, but leave a trace: without the hook the picture
          // turns whenever the phone's screen does.
          debugPrint('prepareVideoTrack failed: $e');
        }
      }
    }
    return m;
  }

  /// Moves the running connection to a new capture with [s]. The old capture
  /// has to end first: flutter_webrtc hands out an already open camera again
  /// and ignores the new size.
  Future<void> _switchVideo(RTCPeerConnection pc, StreamSettings s) async {
    final old = _media;
    _media = null;
    await _stopStream(old);
    final fresh = await _captureVideo(s);
    try {
      await _applyEncoding(s);
      await _videoSender?.replaceTrack(fresh.getVideoTracks().first);
      if (!identical(_pc, pc)) throw StateError('session ended');
    } catch (_) {
      await _stopStream(fresh);
      rethrow;
    }
    _media = fresh;
  }

  Future<MediaStream> _captureAudio() {
    return _getUserMedia({'audio': true, 'video': false});
  }

  Future<void> _openMedia(bool Function() current) async {
    final video = await _captureVideo(_settings);
    if (!current()) {
      await _stopStream(video);
      throw StateError('session ended');
    }
    _media = video;
    if (_settings.audioEnabled) {
      final audio = await _captureAudio();
      if (!current()) {
        await _stopStream(audio);
        throw StateError('session ended');
      }
      _audioMedia = audio;
    }
  }

  Future<void> _stopStream(MediaStream? m) async {
    if (m == null) return;
    try {
      for (final t in m.getTracks()) {
        await t.stop();
      }
    } catch (_) {}
    try {
      await m.dispose();
    } catch (_) {}
  }

  /// Runs before pictures start or restart. Best effort: a failed
  /// bitrate/frame-rate limit must never abort a session or a settings change.
  ///
  /// Without pictures WebRTC's bandwidth estimate is only that of the sound
  /// (300 kbit/s in a new session). It would shrink the first pictures to
  /// match, and growing back takes half a minute. So begin at the full rate
  /// and size; after a few seconds WebRTC may go lower, down to a quarter of
  /// the rate, if the network is slow.
  Future<void> _applyEncoding(StreamSettings s, {bool full = true}) async {
    _fullRate?.cancel();
    final sender = _videoSender;
    if (sender == null) return;
    if (full) {
      _fullRate = Timer(const Duration(seconds: 3),
          () => unawaited(_applyEncoding(s, full: false)));
    }
    try {
      final target = targetBitrateBps(s);
      final p = sender.parameters;
      p.degradationPreference = full
          ? RTCDegradationPreference.MAINTAIN_FRAMERATE_AND_RESOLUTION
          : RTCDegradationPreference.MAINTAIN_FRAMERATE;
      final encodings = p.encodings ?? [RTCRtpEncoding()];
      for (final e in encodings) {
        e.maxBitrate = target;
        e.minBitrate = full ? target : target ~/ 4;
        e.maxFramerate = s.fps;
      }
      p.encodings = encodings;
      await sender.setParameters(p);
    } catch (_) {}
  }

  /// Runs [f] after every previously queued operation finished.
  Future<T> _serial<T>(Future<T> Function() f) {
    final run = _tail.then((_) => f());
    _tail = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  @override
  Future<void> applySettings(StreamSettings s) => _serial(() => _apply(s));

  Future<void> _apply(StreamSettings s) async {
    // Capabilities are normally loaded by start(); applySettings may run
    // before that, so load them lazily. State is untouched if loading fails.
    final CameraCapabilities caps;
    try {
      caps = await ensureCapabilities(_caps, loadCapabilities);
    } catch (e) {
      throw StateError('capabilities_unavailable: $e');
    }
    _caps = caps;
    final reason = validateRequest(_caps, s);
    if (reason != null) throw ArgumentError(reason);
    final pc = _pc;
    if (pc == null) {
      _settings = s;
      if (!_settingsChanges.isClosed) _settingsChanges.add(_settings);
      return;
    }
    final cur = _settings;
    // No capture: a failed change could not reopen the camera, so try again.
    final videoChanged = _media == null ||
        s.width != cur.width ||
        s.height != cur.height ||
        s.fps != cur.fps ||
        s.camera != cur.camera;
    final audioChanged = s.audioEnabled != cur.audioEnabled;

    MediaStream? freshAudio;
    final oldAudio = _audioMedia;
    try {
      if (videoChanged) await _switchVideo(pc, s);
      if (audioChanged) {
        final audioSender = _audioSender;
        if (audioSender == null) throw StateError('no audio sender');
        if (s.audioEnabled) {
          freshAudio = await _captureAudio();
          final tracks = freshAudio.getAudioTracks();
          if (tracks.isEmpty) throw StateError('no audio track');
          await audioSender.replaceTrack(tracks.first);
        } else {
          await audioSender.replaceTrack(null);
        }
      }
      if (!identical(_pc, pc)) throw StateError('session ended');
    } catch (_) {
      // Keep the old settings; reopen the camera with them.
      await _stopStream(freshAudio);
      if (videoChanged && identical(_pc, pc)) {
        try {
          await _switchVideo(pc, cur);
        } catch (_) {}
      }
      rethrow;
    }

    // Commit only now that capture + replaceTrack succeeded.
    _settings = s;
    if (audioChanged) {
      _audioMedia = freshAudio;
      await _stopStream(oldAudio);
    }
    if (!_settingsChanges.isClosed) _settingsChanges.add(_settings);
    _sendState();
  }

  void _sendState() {
    final c = _control;
    if (c == null || c.state != RTCDataChannelState.RTCDataChannelOpen) return;
    try {
      c.send(RTCDataChannelMessage(
          encodeMessage(SettingsState(_settings, _caps))));
    } catch (_) {}
  }

  Future<void> _onControlMessage(RTCDataChannelMessage raw) async {
    try {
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
        case RememberRequest(:final name):
          if (_credentialId == pinCredentialId && _remember.tryConsume()) {
            final c = _control; // grant goes to the channel that asked
            final label = sanitizeDeviceName(name);
            final g =
                await trusted.add(label.isEmpty ? trusted.nextLabel() : label);
            c?.send(RTCDataChannelMessage(
                encodeMessage(TrustedGrant(g.id, g.secret))));
          }
        default:
          break;
      }
    } catch (_) {
      // A peer-controlled message must never surface as an unhandled error.
    }
  }

  Future<void> _teardown() async {
    final ended = _sessionEnded;
    try {
      await _teardownResources();
    } finally {
      if (ended != null && !ended.isCompleted) ended.complete();
    }
  }

  Future<void> _teardownResources() async {
    final pc = _pc;
    final media = _media;
    final audio = _audioMedia;
    _pc = null;
    _control = null;
    _media = null;
    _audioMedia = null;
    _videoSender = null;
    _audioSender = null;
    _fullRate?.cancel();
    _key = null;
    _credentialId = null;
    _mediaUp = false;
    _remember.reset();
    await _stopStream(media);
    await _stopStream(audio);
    try {
      await pc?.close();
    } catch (_) {}
  }
}
