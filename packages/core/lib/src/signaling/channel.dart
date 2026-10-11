import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:async/async.dart';

import '../messages.dart';

class ProtocolException implements Exception {
  ProtocolException(this.message);
  final String message;
  @override
  String toString() => 'ProtocolException: $message';
}

abstract interface class MessageChannel {
  void send(Message m);
  Future<Message> receive({Duration timeout = const Duration(seconds: 15)});
  Future<void> close();
}

/// In-memory channel pair for tests.
class MemoryChannel implements MessageChannel {
  MemoryChannel._(this._in);

  final StreamController<Message> _in;
  late final MemoryChannel _peer;
  late final StreamQueue<Message> _queue = StreamQueue(_in.stream);

  static (MemoryChannel, MemoryChannel) pair() {
    final a = MemoryChannel._(StreamController<Message>());
    final b = MemoryChannel._(StreamController<Message>());
    a._peer = b;
    b._peer = a;
    return (a, b);
  }

  @override
  void send(Message m) {
    if (!_peer._in.isClosed) _peer._in.add(m);
  }

  @override
  Future<Message> receive(
      {Duration timeout = const Duration(seconds: 15)}) async {
    try {
      return await _queue.next.timeout(timeout);
    } on StateError {
      throw ProtocolException('channel closed');
    } on TimeoutException {
      throw ProtocolException('timeout');
    }
  }

  @override
  Future<void> close() async {
    // Not awaited: close() on a controller nobody listened to never completes.
    unawaited(_in.close());
    unawaited(_peer._in.close());
  }
}

class WebSocketMessageChannel implements MessageChannel {
  WebSocketMessageChannel(this._ws) : _queue = StreamQueue(_ws);

  final WebSocket _ws;
  final StreamQueue<dynamic> _queue;

  @override
  void send(Message m) => _ws.add(encodeMessage(m));

  @override
  Future<Message> receive(
      {Duration timeout = const Duration(seconds: 15)}) async {
    final Object? raw;
    try {
      raw = await _queue.next.timeout(timeout);
    } on StateError {
      throw ProtocolException('channel closed');
    } on TimeoutException {
      throw ProtocolException('timeout');
    } on Object {
      throw ProtocolException('transport error');
    }
    if (raw is! String) throw ProtocolException('binary frame');
    // maxMessageBytes is a UTF-16 length check in decodeMessage; also cap the
    // real wire size. Cheap pre-check first: >3 bytes per UTF-16 unit is
    // impossible, so only exact-measure when it could matter.
    if (raw.length > maxMessageBytes ||
        (raw.length * 3 > maxMessageBytes &&
            utf8.encode(raw).length > maxMessageBytes)) {
      throw ProtocolException('frame too large');
    }
    try {
      return decodeMessage(raw);
    } on FormatException catch (e) {
      throw ProtocolException(e.message);
    }
  }

  @override
  Future<void> close() => _ws.close();
}
