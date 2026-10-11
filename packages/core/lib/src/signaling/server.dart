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
      final WebSocket ws;
      try {
        ws = await WebSocketTransformer.upgrade(req);
      } catch (_) {
        // A failed upgrade must not take the server down.
        return;
      }
      try {
        // Close idle/dead sockets via ping; frame size is bounded in
        // WebSocketMessageChannel.receive.
        ws.pingInterval = const Duration(seconds: 10);
        // The callback owns the channel. It may be async; never let its
        // failure (sync or async) escape and crash the server.
        final dynamic result = (onChannel as Function)(WebSocketMessageChannel(ws));
        if (result is Future) {
          unawaited(result.then<void>((_) {}, onError: (Object _) {}));
        }
      } catch (_) {}
    }, onError: (_) {});
    return http.port;
  }

  Future<void> stop() async {
    await _http?.close(force: true);
    _http = null;
  }
}
