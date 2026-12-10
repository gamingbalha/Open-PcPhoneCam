import 'dart:async';
import 'dart:io';

import 'package:multicast_dns/multicast_dns.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

abstract interface class DiscoveryService {
  Stream<List<PhoneEndpoint>> get phones;
  Future<void> start();
  Future<void> stop();
}

/// A phone found by one mDNS scan.
typedef DiscoveredPhone = PhoneEndpoint;

final _portPattern = RegExp(r'^\d{1,5}$');
final _bracketed = RegExp(r'^\[([^\]\s]+)\]:(.*)$');

PhoneEndpoint? parseManualAddress(String input) {
  final s = input.trim();
  String host;
  String portText;
  final m = _bracketed.firstMatch(s);
  if (m != null) {
    host = m.group(1)!;
    portText = m.group(2)!;
  } else {
    final parts = s.split(':');
    if (parts.length != 2) return null;
    host = parts[0].trim();
    portText = parts[1];
  }
  if (host.isEmpty || host.contains(RegExp(r'\s'))) return null;
  if (!_portPattern.hasMatch(portText)) return null;
  final port = int.parse(portText);
  if (port < 1 || port > 65535) return null;
  return PhoneEndpoint(
      name: host, deviceId: 'manual:$host', host: host, port: port);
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

/// Anyone on the LAN can advertise; never show a raw, unchecked name.
String _displayName(String raw) {
  final s = sanitizeDeviceName(raw);
  return s.isEmpty ? 'Phone' : s;
}

/// Display name for a PTR instance name such as
/// `My.Phone._pcphonecam._tcp.local`: the label before the service suffix.
String instanceNameFromPtr(String domainName) {
  final suffix = '.$serviceType.local';
  if (domainName.length > suffix.length &&
      domainName.toLowerCase().endsWith(suffix.toLowerCase())) {
    return domainName.substring(0, domainName.length - suffix.length);
  }
  final i = domainName.indexOf('.');
  return i > 0 ? domainName.substring(0, i) : domainName;
}

/// Pure bookkeeping for the visible phone list: a phone stays visible until
/// it has been missed in [maxMisses] consecutive successful scans.
class PhoneListTracker {
  PhoneListTracker({this.maxMisses = 3});

  final int maxMisses;
  final _phones = <String, PhoneEndpoint>{};
  final _misses = <String, int>{};
  String _signature = '';

  List<PhoneEndpoint> get visible => List.unmodifiable(_phones.values);

  /// Feeds the results of one successful scan. Returns true if the visible
  /// list changed as a result.
  bool update(Iterable<PhoneEndpoint> scan) {
    final seen = {for (final p in scan) p.deviceId: p};
    for (final e in seen.entries) {
      _phones[e.key] = e.value;
      _misses[e.key] = 0;
    }
    for (final id in _phones.keys.toList()) {
      if (seen.containsKey(id)) continue;
      final n = (_misses[id] ?? 0) + 1;
      if (n >= maxMisses) {
        _phones.remove(id);
        _misses.remove(id);
      } else {
        _misses[id] = n;
      }
    }
    final sig = (_phones.values
            .map((p) => '${p.deviceId}|${p.name}|${p.host}|${p.port}')
            .toList()
          ..sort())
        .join('\n');
    final changed = sig != _signature;
    _signature = sig;
    return changed;
  }
}

/// Seam over the actual mDNS querying so scan logic is testable.
abstract interface class MdnsLookup {
  /// Performs one scan. Throws if the network is unavailable.
  Future<List<DiscoveredPhone>> scan();

  /// Drops the underlying client so the next [scan] rebuilds it.
  Future<void> reset();

  /// Releases resources.
  Future<void> close();
}

class MulticastDnsLookup implements MdnsLookup {
  MDnsClient? _client;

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
    // Skip loopback and link-local-only adapters (disconnected Wi-Fi, Wi-Fi
    // Direct): on Windows joining multicast there can block the UI thread for
    // seconds or fail with WSAENOPROTOOPT, which aborts start() entirely.
    await client.start(
        interfacesFactory: (type) => NetworkInterface.list(type: type));
    _client = client;
    return client;
  }

  void _drop(MDnsClient c) {
    // Only clear/stop the client we used; a newer one may have replaced it.
    if (identical(_client, c)) _client = null;
    try {
      c.stop();
    } catch (_) {}
  }

  @override
  Future<List<DiscoveredPhone>> scan() async {
    final c = await _ensureClient();
    try {
      final ptrNames = <String>{};
      await for (final ptr in c.lookup<PtrResourceRecord>(
          ResourceRecordQuery.serverPointer('$serviceType.local'),
          timeout: const Duration(seconds: 2))) {
        ptrNames.add(ptr.domainName);
      }
      final results = await Future.wait(
          ptrNames.map((n) => _resolve(c, n).catchError((_) => null)));
      return [
        for (final r in results)
          if (r != null) r
      ];
    } catch (_) {
      _drop(c);
      rethrow;
    }
  }

  Future<DiscoveredPhone?> _resolve(MDnsClient c, String domainName) async {
    const t = Duration(seconds: 1);
    SrvResourceRecord? srv;
    await for (final r in c.lookup<SrvResourceRecord>(
        ResourceRecordQuery.service(domainName),
        timeout: t)) {
      srv = r;
      break;
    }
    if (srv == null) return null;
    var deviceId = domainName;
    try {
      await for (final txt in c.lookup<TxtResourceRecord>(
          ResourceRecordQuery.text(domainName),
          timeout: t)) {
        final id = parseDeviceIdFromTxt(txt.text);
        if (id != null) {
          deviceId = id;
          break;
        }
      }
    } catch (_) {
      // Malformed TXT: fall back to the PTR domain name.
    }
    await for (final ip in c.lookup<IPAddressResourceRecord>(
        ResourceRecordQuery.addressIPv4(srv.target),
        timeout: t)) {
      return PhoneEndpoint(
        name: _displayName(instanceNameFromPtr(domainName)),
        deviceId: deviceId,
        host: ip.address.address,
        port: srv.port,
      );
    }
    return null;
  }

  @override
  Future<void> reset() async {
    final c = _client;
    _client = null;
    try {
      c?.stop();
    } catch (_) {}
  }

  @override
  Future<void> close() => reset();
}

class MdnsDiscoveryService implements DiscoveryService {
  MdnsDiscoveryService({
    MdnsLookup? lookup,
    this.interval = const Duration(seconds: 4),
    this.emptyScansBeforeReset = 5,
  }) : _lookup = lookup ?? MulticastDnsLookup();

  final MdnsLookup _lookup;
  final Duration interval;
  final int emptyScansBeforeReset;

  final _controller = StreamController<List<PhoneEndpoint>>.broadcast();
  final _tracker = PhoneListTracker();
  Timer? _timer;
  bool _scanning = false;
  bool _stopped = true;
  bool _emittedOnce = false;
  int _emptyScans = 0;

  @override
  Stream<List<PhoneEndpoint>> get phones => _controller.stream;

  /// Starts discovery and returns immediately; the first scan runs in the
  /// background. Never throws: when the network is unavailable an empty list
  /// is emitted and the next periodic tick retries.
  @override
  Future<void> start() async {
    if (!_stopped) return;
    _stopped = false;
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) => _scan());
    unawaited(_scan());
  }

  Future<void> _scan() async {
    if (_scanning || _stopped) return;
    _scanning = true;
    try {
      final found = await _lookup.scan();
      if (_stopped) return;
      final changed = _tracker.update(found);
      if (changed || !_emittedOnce) _emit();
      _emptyScans = found.isEmpty ? _emptyScans + 1 : 0;
    } catch (_) {
      // No network / socket error: retry on the next tick.
      if (_stopped) return;
      if (!_emittedOnce) _emit();
      _emptyScans++;
    } finally {
      _scanning = false;
    }
    if (_emptyScans >= emptyScansBeforeReset && !_stopped) {
      _emptyScans = 0;
      try {
        await _lookup.reset();
      } catch (_) {}
    }
  }

  void _emit() {
    _emittedOnce = true;
    if (!_controller.isClosed) _controller.add(_tracker.visible);
  }

  /// Stops scanning. Idempotent; the service can be [start]ed again.
  @override
  Future<void> stop() async {
    _stopped = true;
    _timer?.cancel();
    _timer = null;
    try {
      await _lookup.reset();
    } catch (_) {}
  }

  /// Stops and closes the [phones] stream; the service cannot be reused.
  Future<void> dispose() async {
    await stop();
    if (!_controller.isClosed) await _controller.close();
  }
}
