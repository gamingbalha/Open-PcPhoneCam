import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:multicast_dns/multicast_dns.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

abstract interface class DiscoveryService {
  Stream<List<PhoneEndpoint>> get phones;
  Future<void> start();
  Future<void> stop();
}

PhoneEndpoint? parseManualAddress(String input) {
  final parts = input.trim().split(':');
  if (parts.length != 2 || parts[0].isEmpty) return null;
  final port = int.tryParse(parts[1]);
  if (port == null || port < 1 || port > 65535) return null;
  return PhoneEndpoint(
      name: parts[0], deviceId: 'manual:${parts[0]}', host: parts[0], port: port);
}

/// Extracts the device id from a TXT record's text (lines like `id=<deviceId>`).
/// Returns null when there is no non-empty `id=` entry.
String? parseDeviceIdFromTxt(String txt) {
  String? result;
  for (final raw in txt.split('\n')) {
    final line = raw.trim();
    if (line.startsWith('id=') && line.length > 3) {
      result = line.substring(3);
    }
  }
  return result;
}

class MdnsDiscoveryService implements DiscoveryService {
  final _controller = StreamController<List<PhoneEndpoint>>.broadcast();
  final _found = <String, PhoneEndpoint>{};
  Timer? _timer;
  MDnsClient? _client;
  bool _scanning = false;
  bool _stopped = false;

  @override
  Stream<List<PhoneEndpoint>> get phones => _controller.stream;

  /// Starts discovery. Never throws: when the network is unavailable an empty
  /// list is emitted and the next periodic tick retries.
  @override
  Future<void> start() async {
    _stopped = false;
    _timer?.cancel();
    await _scan();
    if (_stopped) return;
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _scan());
  }

  Future<MDnsClient> _ensureClient() async {
    final existing = _client;
    if (existing != null) return existing;
    final client = MDnsClient(
      rawDatagramSocketFactory: (host, port,
          {bool reuseAddress = true, bool reusePort = false, int ttl = 1}) {
        // reusePort is unsupported on Windows; keep it false.
        return RawDatagramSocket.bind(host, port,
            reuseAddress: true, reusePort: false, ttl: ttl);
      },
    );
    await client.start();
    _client = client;
    return client;
  }

  Future<void> _scan() async {
    if (_scanning || _stopped) return;
    _scanning = true;
    final seen = <String, PhoneEndpoint>{};
    try {
      final c = await _ensureClient();
      await for (final ptr in c.lookup<PtrResourceRecord>(
          ResourceRecordQuery.serverPointer('$serviceType.local'))) {
        try {
          await for (final srv in c.lookup<SrvResourceRecord>(
              ResourceRecordQuery.service(ptr.domainName))) {
            var deviceId = ptr.domainName;
            try {
              await for (final txt in c.lookup<TxtResourceRecord>(
                  ResourceRecordQuery.text(ptr.domainName))) {
                final id = parseDeviceIdFromTxt(txt.text);
                if (id != null) deviceId = id;
              }
            } catch (_) {
              // Malformed TXT: fall back to the PTR domain name.
            }
            await for (final ip in c.lookup<IPAddressResourceRecord>(
                ResourceRecordQuery.addressIPv4(srv.target))) {
              final name = ptr.domainName.split('.').first;
              seen[deviceId] = PhoneEndpoint(
                name: utf8.decode(utf8.encode(name), allowMalformed: true),
                deviceId: deviceId,
                host: ip.address.address,
                port: srv.port,
              );
              break;
            }
          }
        } catch (_) {
          // One bad phone entry must not abort the whole scan.
        }
      }
    } catch (_) {
      // No network / socket error: drop the client so the next tick rebuilds
      // it, and publish an empty list if we have nothing yet.
      _client?.stop();
      _client = null;
      _scanning = false;
      if (!_stopped && _found.isEmpty) _emit();
      return;
    }
    _scanning = false;
    if (_stopped) return;
    _found
      ..clear()
      ..addAll(seen);
    _emit();
  }

  void _emit() {
    if (!_controller.isClosed) _controller.add(_found.values.toList());
  }

  /// Stops scanning. Idempotent; the service can be [start]ed again.
  @override
  Future<void> stop() async {
    _stopped = true;
    _timer?.cancel();
    _timer = null;
    _client?.stop();
    _client = null;
  }

  /// Stops and closes the [phones] stream; the service cannot be reused.
  Future<void> dispose() async {
    await stop();
    if (!_controller.isClosed) await _controller.close();
  }
}
