import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../backoff.dart';
import '../crypto/srp.dart';
import '../discovery.dart';
import '../messages.dart';
import '../models.dart';
import '../signaling/channel.dart';
import '../signaling/handshake.dart';
import '../signaling/server.dart' show signalingCompression;
import '../transport.dart';
import 'policy.dart';

/// Offer failed MAC verification or was not an offer: not retried.
class _BadOfferException implements Exception {}

class WebRtcReceiverTransport implements ReceiverTransport {
  final _state = StreamController<TransportState>.broadcast();
  final _settingsChanges = StreamController<void>.broadcast();
  final _rejections = StreamController<String>.broadcast();
  final _grants = StreamController<({String id, String secret})>.broadcast();
  final _renderer = RTCVideoRenderer();
  final _backoff = Backoff();

  TransportState _current = TransportState.idle;
  RTCPeerConnection? _pc;
  RTCDataChannel? _control;
  StreamSettings? _effective;
  CameraCapabilities? _caps;
  String? _lastFailure;
  bool _rendererReady = false;
  bool _disposed = false;

  // Kept for automatic reconnect.
  PhoneEndpoint? _endpoint;
  String? _credentialId;
  String? _secret;
  bool _remember = false;
  bool _wantConnected = false;

  /// True once a stream was established; only then do drops reconnect.
  bool _established = false;

  /// Incremented by connect()/disconnect() so stale attempts abort quietly.
  int _generation = 0;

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
    if (!_state.isClosed) _state.add(s);
  }

  @override
  Future<void> connect(
    PhoneEndpoint endpoint, {
    required String credentialId,
    required String secret,
    bool remember = false,
  }) async {
    _generation++;
    await _closePeer();
    _endpoint = endpoint;
    _credentialId = credentialId;
    _secret = secret;
    _remember = remember;
    _wantConnected = true;
    _established = false;
    _lastFailure = null;
    _backoff.reset();
    await _attempt(_generation);
  }

  bool _stale(int gen) => gen != _generation || !_wantConnected || _disposed;

  Future<void> _attempt(int gen) async {
    WebSocket? ws;
    RTCPeerConnection? pc;
    try {
      if (!_rendererReady) {
        await _renderer.initialize();
        _rendererReady = true;
      }
      if (_stale(gen)) return;
      _set(_current == TransportState.reconnecting
          ? TransportState.reconnecting
          : TransportState.connecting);
      ws = await WebSocket.connect(
              'ws://${_endpoint!.host}:${_endpoint!.port}',
              compression: signalingCompression)
          .timeout(const Duration(seconds: 5));
      if (_stale(gen)) {
        await ws.close();
        return;
      }
      final ch = WebSocketMessageChannel(ws);
      final key = await runClientHandshake(ch,
          credentialId: _credentialId!, secret: _secret!);

      final offer = await ch.receive();
      if (offer is AuthFail) {
        // e.g. camera_unavailable: the phone could not set the session up.
        throw AuthException(offer.reason,
            retryAfterSeconds: offer.retryAfterSeconds);
      }
      if (offer is! Offer || !macEquals(offer.mac, offerMac(key, offer.sdp))) {
        throw _BadOfferException();
      }
      if (_stale(gen)) {
        await ws.close();
        return;
      }

      pc = await createPeerConnection({
        'sdpSemantics': 'unified-plan',
        'iceServers': <Map<String, Object?>>[],
      });
      final peer = pc;
      if (_stale(gen)) {
        await peer.close();
        await ws.close();
        return;
      }
      _pc = peer;
      peer.onTrack = (e) {
        if (!identical(_pc, peer)) return;
        if (e.streams.isNotEmpty) _renderer.srcObject = e.streams.first;
      };
      // The desktop renderer finds the stream by id, and it is only
      // registered when onAddStream fires, which can come after both
      // onTrack calls; attach again then or the picture stays black.
      peer.onAddStream = (stream) {
        if (identical(_pc, peer)) _renderer.srcObject = stream;
      };
      peer.onDataChannel = (dc) {
        if (!identical(_pc, peer)) return;
        _control = dc;
        dc.onMessage = _onControl;
        dc.onDataChannelState = (s) {
          if (s == RTCDataChannelState.RTCDataChannelOpen && _remember) {
            try {
              dc.send(RTCDataChannelMessage(
                  encodeMessage(RememberRequest(Platform.localHostname))));
            } catch (_) {}
          }
        };
      };
      peer.onConnectionState = (s) {
        if (!identical(_pc, peer)) return;
        if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          _backoff.reset();
          _established = true;
          _lastFailure = null;
          _set(TransportState.connected);
        } else if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
            s == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
          unawaited(_onLost(gen));
        }
      };

      await peer.setRemoteDescription(
          RTCSessionDescription(offer.sdp, 'offer'));
      final answer = await peer.createAnswer();
      await peer.setLocalDescription(answer);
      await _waitIceComplete(peer);
      final local = (await peer.getLocalDescription())!;
      ch.send(Answer(local.sdp!, answerMac(key, local.sdp!)));
      await ch.close();
      // Neither side may hang forever waiting for the media connection.
      final startedAt = DateTime.now();
      unawaited(() async {
        await Future<void>.delayed(receiverConnectTimeout);
        if (!identical(_pc, peer) || _stale(gen)) return;
        if (setupDeadlineExpired(
            startedAt: startedAt,
            now: DateTime.now(),
            connected: _current == TransportState.connected,
            limit: receiverConnectTimeout)) {
          _lastFailure ??= 'unreachable';
          await _onLost(gen);
        }
      }());
    } on AuthException catch (e) {
      await _discardAttempt(ws, pc);
      if (_stale(gen)) return;
      _lastFailure = e.reason;
      if (_established && isRetryableWhileReconnecting(e.reason)) {
        // Raced the phone's busy flag / lockout: keep retrying.
        await _onLost(gen,
            delay: reconnectDelay(
                e.reason, e.retryAfterSeconds, _backoff.next()));
        return;
      }
      _wantConnected = false; // never retry a rejected credential
      _set(TransportState.failed);
    } on _BadOfferException {
      await _discardAttempt(ws, pc);
      if (_stale(gen)) return;
      _lastFailure = 'protocol';
      _wantConnected = false; // tampered/wrongly keyed offer: no retry
      _set(TransportState.failed);
    } catch (_) {
      await _discardAttempt(ws, pc);
      await _onLost(gen);
    }
  }

  Future<void> _discardAttempt(WebSocket? ws, RTCPeerConnection? pc) async {
    try {
      await ws?.close();
    } catch (_) {}
    if (pc != null && identical(_pc, pc)) {
      await _closePeer();
    } else {
      try {
        await pc?.close();
      } catch (_) {}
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

  Future<void> _onLost(int gen, {Duration? delay}) async {
    if (_stale(gen)) return;
    await _closePeer();
    if (_stale(gen)) return;
    if (!_established) {
      // The stream was never up: report instead of looping.
      _lastFailure ??= 'unreachable';
      _wantConnected = false;
      _set(TransportState.failed);
      return;
    }
    _set(TransportState.reconnecting);
    await Future<void>.delayed(delay ?? _backoff.next());
    if (!_stale(gen)) await _attempt(gen);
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
        if (!_settingsChanges.isClosed) _settingsChanges.add(null);
      case SettingsRejected(:final reason):
        if (!_rejections.isClosed) _rejections.add(reason);
      case TrustedGrant(:final id, :final secret):
        // Reconnect with the granted credential, and never ask again.
        _credentialId = id;
        _secret = secret;
        _remember = false;
        if (!_grants.isClosed) _grants.add((id: id, secret: secret));
      default:
        break;
    }
  }

  @override
  Future<void> requestSettings(StreamSettings s) async {
    try {
      _control?.send(RTCDataChannelMessage(encodeMessage(SettingsRequest(s))));
    } catch (_) {}
  }

  @override
  Widget buildVideoView({required int quarterTurns}) =>
      ValueListenableBuilder<RTCVideoValue>(
        valueListenable: _renderer,
        builder: (context, v, _) {
          final id = _renderer.textureId;
          if (id == null || v.width == 0 || v.height == 0) {
            return const SizedBox.expand();
          }
          // The desktop renderer applies a frame's rotation tag but squeezes
          // the result into the unrotated buffer size, so for 90°/270° the
          // texture must be drawn with width and height swapped.
          final sideways = v.rotation == 90 || v.rotation == 270;
          return FittedBox(
            child: RotatedBox(
              quarterTurns: quarterTurns,
              child: SizedBox(
                  width: sideways ? v.height : v.width,
                  height: sideways ? v.width : v.height,
                  child: Texture(textureId: id)),
            ),
          );
        },
      );

  Future<void> _closePeer() async {
    final pc = _pc;
    final dc = _control;
    _pc = null;
    _control = null;
    try {
      await dc?.close();
    } catch (_) {}
    // Deliberately not clearing srcObject: that resets the Dart-side frame
    // size/rotation while the native renderer keeps its rotation, so after a
    // reconnect the picture could be drawn with a stale shape. The next
    // session's track replaces this one.
    try {
      await pc?.close();
    } catch (_) {}
  }

  @override
  Future<void> disconnect() async {
    _wantConnected = false;
    _generation++;
    await _closePeer();
    _set(TransportState.closed);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    await disconnect();
    _disposed = true;
    await _renderer.dispose();
    await _state.close();
    await _settingsChanges.close();
    await _rejections.close();
    await _grants.close();
  }
}
