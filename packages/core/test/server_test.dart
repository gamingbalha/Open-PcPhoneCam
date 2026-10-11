import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

/// Completes when the server closes the connection (the client's stream ends).
Future<void> _closedByServer(WebSocket ws) {
  final c = Completer<void>();
  ws.listen((_) {}, onDone: c.complete, onError: (Object _) {});
  return c.future.timeout(const Duration(seconds: 3));
}

void main() {
  test('delivers a decoded message from a client', () async {
    final received = Completer<Message>();
    final server = SignalingServer(onChannel: (ch) async {
      received.complete(await ch.receive());
    });
    final port = await server.start();
    final ws = await WebSocket.connect('ws://127.0.0.1:$port');
    ws.add(encodeMessage(const Bye()));
    expect(await received.future, isA<Bye>());
    await ws.close();
    await server.stop();
  });

  test('garbage frame yields ProtocolException; server keeps serving '
      '(review focus 4)', () async {
    final errors = <Object>[];
    final good = Completer<Message>();
    var n = 0;
    final server = SignalingServer(onChannel: (ch) async {
      n++;
      try {
        final m = await ch.receive();
        if (!good.isCompleted) good.complete(m);
      } catch (e) {
        errors.add(e);
        await ch.close();
      }
    });
    final port = await server.start();

    final bad = await WebSocket.connect('ws://127.0.0.1:$port');
    bad.add('{{{not json');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(errors.single, isA<ProtocolException>());

    final ok = await WebSocket.connect('ws://127.0.0.1:$port');
    ok.add(encodeMessage(const Bye()));
    expect(await good.future, isA<Bye>());
    expect(n, 2);
    await bad.close();
    await ok.close();
    await server.stop();
  });

  test('oversized frame is rejected', () async {
    final errors = <Object>[];
    final server = SignalingServer(onChannel: (ch) async {
      try {
        await ch.receive();
      } catch (e) {
        errors.add(e);
      }
    });
    final port = await server.start();
    final ws = await WebSocket.connect('ws://127.0.0.1:$port');
    ws.add('x' * (maxMessageBytes + 10));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(errors.single, isA<ProtocolException>());
    await ws.close();
    await server.stop();
  });

  test('multi-byte frame within UTF-16 cap but over byte cap is rejected '
      'before decoding', () async {
    final errors = <Object>[];
    final server = SignalingServer(onChannel: (ch) async {
      try {
        await ch.receive();
      } catch (e) {
        errors.add(e);
      }
    });
    final port = await server.start();
    final ws = await WebSocket.connect('ws://127.0.0.1:$port');
    // 30000 UTF-16 units (< 65536) but 90000 UTF-8 bytes.
    ws.add('€' * 30000);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(errors.single, isA<ProtocolException>());
    expect((errors.single as ProtocolException).message, 'frame too large');
    await ws.close();
    await server.stop();
  });

  test('socket that closes without sending, and a throwing callback, do not '
      'crash the server', () async {
    final errors = <Object>[];
    var n = 0;
    final second = Completer<Message>();
    final server = SignalingServer(onChannel: (ch) async {
      n++;
      if (n == 1) {
        try {
          await ch.receive();
        } catch (e) {
          errors.add(e);
        }
        throw StateError('callback failure');
      }
      if (n == 2) throw StateError('sync-ish failure');
      second.complete(await ch.receive());
    });
    final port = await server.start();

    final a = await WebSocket.connect('ws://127.0.0.1:$port');
    await a.close();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(errors.single, isA<ProtocolException>());

    final b = await WebSocket.connect('ws://127.0.0.1:$port');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final c = await WebSocket.connect('ws://127.0.0.1:$port');
    c.add(encodeMessage(const Bye()));
    expect(await second.future, isA<Bye>());
    await b.close();
    await c.close();
    await server.stop();
  });

  test('callback that throws closes the client socket (async and sync)',
      () async {
    for (final asyncThrow in [true, false]) {
      final server = SignalingServer(onChannel: (ch) {
        if (asyncThrow) return Future<void>.error(StateError('boom'));
        throw StateError('boom');
      });
      final port = await server.start();
      final ws = await WebSocket.connect('ws://127.0.0.1:$port');
      await _closedByServer(ws);
      await server.stop();
    }
  });

  test('start called twice returns the same port', () async {
    final server = SignalingServer(onChannel: (ch) {});
    final a = await server.start();
    final b = await server.start();
    expect(b, a);
    await server.stop();
  });

  test('stop closes connections that are still open', () async {
    final server = SignalingServer(onChannel: (ch) async {
      await ch.receive(timeout: const Duration(seconds: 30)).then((_) {},
          onError: (Object _) {});
    });
    final port = await server.start();
    final ws = await WebSocket.connect('ws://127.0.0.1:$port');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final closed = _closedByServer(ws);
    await server.stop();
    await closed;
  });

  test('signaling compression is off (no permessage-deflate zip bombs)',
      () async {
    expect(identical(signalingCompression, CompressionOptions.compressionOff),
        isTrue);
    final server = SignalingServer(onChannel: (ch) async {
      await ch.receive().then((_) {}, onError: (Object _) {});
    });
    final port = await server.start();
    final ws = await WebSocket.connect('ws://127.0.0.1:$port',
        compression: CompressionOptions.compressionDefault);
    expect(ws.extensions, isNot(contains('permessage-deflate')));
    await ws.close();
    await server.stop();
  });

  test('handshake receive timeout closes the unauthenticated socket',
      () async {
    final errors = <Object>[];
    final server = SignalingServer(onChannel: (ch) async {
      try {
        await runServerHandshake(ch,
            lookup: (_) => null,
            guard: PinService(),
            receiveTimeout: const Duration(milliseconds: 100));
      } catch (e) {
        errors.add(e);
      }
    });
    final port = await server.start();
    final ws = await WebSocket.connect('ws://127.0.0.1:$port');
    await _closedByServer(ws); // client sends nothing
    expect(errors.single, isA<ProtocolException>());
    expect((errors.single as ProtocolException).message, 'timeout');
    await server.stop();
  });

  test('default handshake timeout constant is 15 s', () {
    expect(handshakeReceiveTimeout, const Duration(seconds: 15));
  });

  test('sockets beyond the pre-handshake cap are refused', () async {
    final release = Completer<void>();
    final server = SignalingServer(
        maxOpenSockets: 3,
        onChannel: (ch) async {
          await release.future;
        });
    final port = await server.start();
    final held = <WebSocket>[];
    for (var i = 0; i < 3; i++) {
      held.add(await WebSocket.connect('ws://127.0.0.1:$port'));
    }
    await expectLater(
        WebSocket.connect('ws://127.0.0.1:$port'), throwsA(anything));
    // Freeing a slot lets a new client in again.
    release.complete();
    await _closedByServer(held.first);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final again = await WebSocket.connect('ws://127.0.0.1:$port');
    await again.close();
    for (final w in held) {
      await w.close();
    }
    await server.stop();
  });

  test('default cap is 8', () {
    expect(defaultMaxOpenSockets, 8);
  });
}
