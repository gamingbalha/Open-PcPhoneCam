import 'dart:async';
import 'dart:io';

import 'channel.dart';

class SignalingServer {
  SignalingServer({required this.onChannel});

  final FutureOr<void> Function(MessageChannel channel) onChannel;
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
      final WebSocket ws;
      try {
        ws = await WebSocketTransformer.upgrade(req);
      } catch (_) {
        // A failed upgrade must not take the server down.
        return;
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
          unawaited(result.then<void>((_) {}, onError: (Object _) => drop()));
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
