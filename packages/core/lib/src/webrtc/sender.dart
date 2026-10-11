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
  bool _closed = false;
  RTCPeerConnection? _pc;
  MediaStream? _media;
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
  }

  Future<void> _serve(MessageChannel ch) async {
    if (_busy) {
      try {
        ch.send(const AuthFail('busy'));
      } catch (_) {}
      try {
        await ch.close();
      } catch (_) {}
      return;
    }
    _busy = true;
    _channel = ch;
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
      _set(TransportState.connecting);
      await _negotiate(ch);
      _set(TransportState.connected);
    } catch (_) {
      try {
        await _teardown();
      } catch (_) {}
      _set(TransportState.idle);
    } finally {
      if (identical(_channel, ch)) _channel = null;
      try {
        await ch.close();
      } catch (_) {}
    }
  }

  Future<void> _negotiate(MessageChannel ch) async {
    final key = _key!;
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
    control.onMessage = (m) => unawaited(_onControlMessage(m));
    control.onDataChannelState = (s) {
      if (s == RTCDataChannelState.RTCDataChannelOpen) _sendState();
    };
    pc.onConnectionState = (s) {
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          s == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
          s == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        // Ignore events from a peer connection that is no longer current.
        if (!identical(_pc, pc)) return;
        unawaited(_teardown().then((_) => _set(TransportState.idle),
            onError: (Object _) => _set(TransportState.idle)));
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
      p.degradationPreference = RTCDegradationPreference.MAINTAIN_FRAMERATE;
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
    final pc = _pc;
    if (needsRecapture && pc != null) {
      final fresh = await _capture(s);
      final old = _media;
      for (final sender in await pc.getSenders()) {
        final kind = sender.track?.kind;
        if (kind == null) continue;
        final replacement = fresh.getTracks().where((t) => t.kind == kind);
        await sender
            .replaceTrack(replacement.isEmpty ? null : replacement.first);
      }
      _media = fresh;
      for (final t in old?.getTracks() ?? <MediaStreamTrack>[]) {
        await t.stop();
      }
      await old?.dispose();
      await _applyEncoding();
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
        case RememberRequest():
          if (_credentialId == pinCredentialId) {
            final g = await trusted.add('PC ${trusted.entries.length + 1}');
            _control?.send(RTCDataChannelMessage(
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
    final pc = _pc;
    final media = _media;
    _pc = null;
    _control = null;
    _media = null;
    _key = null;
    _credentialId = null;
    _busy = false;
    try {
      for (final t in media?.getTracks() ?? <MediaStreamTrack>[]) {
        await t.stop();
      }
      await media?.dispose();
    } catch (_) {}
    try {
      await pc?.close();
    } catch (_) {}
  }
}
