import 'dart:async';
import 'dart:io';

import 'channel.dart';

/// Compression is disabled on the signaling socket: with permessage-deflate
/// dart:io buffers and inflates a whole message before our 64 KB cap can run,
/// which would allow unauthenticated memory exhaustion (zip bomb).
const CompressionOptions signalingCompression =
    CompressionOptions.compressionOff;

/// Default cap on simultaneously open (or upgrading) signaling sockets.
/// Only one session may run at a time, so a handful of sockets is plenty;
/// extra connections are refused/closed immediately.
const int defaultMaxOpenSockets = 8;

class SignalingServer {
  SignalingServer({
    required this.onChannel,
    this.maxOpenSockets = defaultMaxOpenSockets,
  });

  final FutureOr<void> Function(MessageChannel channel) onChannel;
  final int maxOpenSockets;
  int _upgrading = 0;
  HttpServer? _http;
  int? _port;
  Future<int>? _starting;
  final _open = <WebSocketMessageChannel>{};

  /// Starts listening on all IPv4 interfaces. Returns the bound port.
  /// A second call while running (or starting) returns the existing port.
  Future<int> start({int port = 0}) => _starting ??= _start(port);

  Future<int> _start(int port) async {
    final HttpServer http;
    try {
      http = await HttpServer.bind(InternetAddress.anyIPv4, port);
    } catch (_) {
      _starting = null;
      rethrow;
    }
    _http = http;
    _port = http.port;
    http.listen((req) async {
      if (!WebSocketTransformer.isUpgradeRequest(req)) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }
      if (_open.length + _upgrading >= maxOpenSockets) {
        // Too many sockets that have not finished: refuse without upgrading.
        req.response.statusCode = HttpStatus.serviceUnavailable;
        unawaited(req.response.close().then<void>((_) {},
            onError: (Object _) {}));
        return;
      }
      final WebSocket ws;
      _upgrading++;
      try {
        ws = await WebSocketTransformer.upgrade(req,
            compression: signalingCompression);
      } catch (_) {
        // A failed upgrade must not take the server down.
        return;
      } finally {
        _upgrading--;
      }
      final channel = WebSocketMessageChannel(ws);
      _open.add(channel);
      unawaited(ws.done.then<void>((_) => _open.remove(channel),
          onError: (Object _) => _open.remove(channel)));
      void drop() => unawaited(channel.close().then<void>((_) {},
          onError: (Object _) {}));
      try {
        // Close idle/dead sockets via ping; frame size is bounded in
        // WebSocketMessageChannel.receive.
        ws.pingInterval = const Duration(seconds: 10);
        // The callback owns the channel. It may be async; never let its
        // failure (sync or async) escape and crash the server.
        final result = onChannel(channel);
        if (result is Future<void>) {
          // Whatever the outcome, the callback is done with the socket:
          // never leave it dangling (e.g. after a handshake timeout).
          unawaited(result.then<void>((_) => drop(),
              onError: (Object _) => drop()));
        }
      } catch (_) {
        drop();
      }
    }, onError: (_) {});
    return _port!;
  }

  Future<void> stop() async {
    final http = _http;
    _http = null;
    _port = null;
    _starting = null;
    final open = _open.toList();
    _open.clear();
    for (final c in open) {
      unawaited(c.close().then<void>((_) {}, onError: (Object _) {}));
    }
    await http?.close(force: true);
  }
}
