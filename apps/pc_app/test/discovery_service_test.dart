import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pc_app/discovery_service.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';

PhoneEndpoint ph(String id, {String host = '10.0.0.2'}) =>
    PhoneEndpoint(name: id, deviceId: id, host: host, port: 4242);

class FakeLookup implements MdnsLookup {
  final results = <Object>[]; // List<PhoneEndpoint> or an Exception
  Object fallback = <PhoneEndpoint>[];
  int resets = 0;
  Completer<void>? gate;

  @override
  Future<List<DiscoveredPhone>> scan() async {
    if (gate != null) await gate!.future;
    final r = results.isEmpty ? fallback : results.removeAt(0);
    if (r is Exception) throw r;
    return r as List<DiscoveredPhone>;
  }

  @override
  Future<void> reset() async => resets++;

  @override
  Future<void> close() async {}
}

void main() {
  group('PhoneListTracker', () {
    test('present phone is visible; unchanged scan reports no change', () {
      final t = PhoneListTracker();
      expect(t.update([ph('a')]), isTrue);
      expect(t.visible.map((p) => p.deviceId), ['a']);
      expect(t.update([ph('a')]), isFalse);
    });

    test('missed once or twice stays, third miss removes', () {
      final t = PhoneListTracker();
      t.update([ph('a')]);
      expect(t.update([]), isFalse);
      expect(t.update([]), isFalse);
      expect(t.visible, hasLength(1));
      expect(t.update([]), isTrue);
      expect(t.visible, isEmpty);
    });

    test('reappearing resets the miss counter', () {
      final t = PhoneListTracker();
      t.update([ph('a')]);
      t.update([]);
      t.update([]);
      t.update([ph('a')]);
      t.update([]);
      t.update([]);
      expect(t.visible, hasLength(1));
      t.update([]);
      expect(t.visible, isEmpty);
    });

    test('host change is a change; new phone is a change', () {
      final t = PhoneListTracker();
      t.update([ph('a')]);
      expect(t.update([ph('a', host: '10.0.0.9')]), isTrue);
      expect(t.update([ph('a', host: '10.0.0.9'), ph('b')]), isTrue);
    });
  });

  group('MdnsDiscoveryService', () {
    test('start returns immediately even when scan blocks', () async {
      final l = FakeLookup()..gate = Completer();
      final s = MdnsDiscoveryService(
          lookup: l, interval: const Duration(milliseconds: 20));
      await s.start().timeout(const Duration(seconds: 1));
      await s.stop();
      l.gate!.complete();
      await s.dispose();
    });

    test('emits empty on failure, then phones; no duplicate emits', () async {
      final l = FakeLookup()
        ..results.addAll([Exception('no net'), [ph('a')], [ph('a')]])
        ..fallback = [ph('a')];
      final s = MdnsDiscoveryService(
          lookup: l, interval: const Duration(milliseconds: 20));
      final emitted = <List<String>>[];
      s.phones.listen((p) => emitted.add(p.map((e) => e.deviceId).toList()));
      await s.start();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await s.dispose();
      expect(emitted, [<String>[], ['a']]);
    });

    test('stop is idempotent and start works again', () async {
      final s = MdnsDiscoveryService(
          lookup: FakeLookup(), interval: const Duration(milliseconds: 20));
      await s.start();
      await s.stop();
      await s.stop();
      await s.start();
      await s.dispose();
    });

    test('resets the client after repeated empty scans', () async {
      final l = FakeLookup();
      final s = MdnsDiscoveryService(
          lookup: l,
          interval: const Duration(milliseconds: 10),
          emptyScansBeforeReset: 3);
      await s.start();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final resetsWhileRunning = l.resets;
      await s.dispose();
      expect(resetsWhileRunning, greaterThanOrEqualTo(1));
    });
  });
}
