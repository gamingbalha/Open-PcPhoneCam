import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pc_app/discovery_service.dart';
import 'package:pc_app/file_store.dart';
import 'package:pc_app/pc_controller.dart';
import 'package:pc_app/remembered_phones.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:pcphonecam_core/testing.dart';

class _Discovery implements DiscoveryService {
  final c = StreamController<List<PhoneEndpoint>>.broadcast();
  @override
  Stream<List<PhoneEndpoint>> get phones => c.stream;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
}

const phone = PhoneEndpoint(
    name: 'Pixel', deviceId: 'dev-1', host: '10.0.0.5', port: 4242);

void main() {
  late FakeReceiverTransport t;
  late RememberedPhones remembered;
  late PcController c;

  setUp(() {
    t = FakeReceiverTransport();
    remembered = RememberedPhones(MemoryKeyValueStore());
    c = PcController(
        transport: t, discovery: _Discovery(), remembered: remembered);
  });

  test('connectWithPin uses the pin credential', () async {
    await c.connectWithPin(phone, '123456');
    expect(t.connectCalls.single.credentialId, pinCredentialId);
    expect(t.connectCalls.single.secret, '123456');
  });

  test('remember flag is forwarded and grant is stored', () async {
    await c.connectWithPin(phone, '123456', remember: true);
    expect(t.connectCalls.single.remember, isTrue);
    t.emitGrant(id: 'tok', secret: 'sec');
    await Future<void>.delayed(Duration.zero);
    expect(remembered.lookup('dev-1')!.id, 'tok');
    expect(c.isRemembered(phone), isTrue);
    expect(c.saveWarning, isNull);
  });

  test('connectRemembered uses the stored token', () async {
    await remembered.save('dev-1', 'tok', 'sec');
    await c.connectRemembered(phone);
    expect(t.connectCalls.single.credentialId, 'tok');
    expect(t.connectCalls.single.secret, 'sec');
  });

  test('connectRemembered without a stored token sets an error', () async {
    await c.connectRemembered(phone);
    expect(c.error, 'No saved token for this phone. Enter its PIN.');
    expect(t.connectCalls, isEmpty);
    expect(c.connection, TransportState.idle);
  });

  test('disconnect and a new attempt clear error and save warning', () async {
    t.failWith('bad_credentials');
    await c.connectWithPin(phone, '000000');
    expect(c.error, isNotNull);
    await c.disconnect();
    expect(c.error, isNull);
    expect(c.saveWarning, isNull);
    t.failWith('busy');
    await c.connectWithPin(phone, '000000');
    expect(c.error, contains('another PC'));
    await c.connectWithPin(phone, '123456');
    expect(c.error, isNull);
    expect(t.connectCalls.length, 3);
  });

  test('requestSettings surfaces a thrown error instead of propagating',
      () async {
    final bad = _ThrowingTransport();
    final c2 = PcController(
        transport: bad, discovery: _Discovery(), remembered: remembered);
    await c2.requestSettings(StreamSettings.defaults);
    expect(c2.error, isNotNull);
    c2.dispose();
  });

  test('auth failure exposes a readable error', () async {
    t.failWith('bad_credentials');
    await c.connectWithPin(phone, '000000');
    expect(c.error, contains('PIN'));
  });

  test('locked_out error mentions waiting', () async {
    t.failWith('locked_out');
    await c.connectWithPin(phone, '000000');
    expect(c.error, contains('Too many'));
  });

  test('rejected remembered token is forgotten', () async {
    await remembered.save('dev-1', 'tok', 'sec');
    t.failWith('bad_credentials');
    await c.connectRemembered(phone);
    expect(c.isRemembered(phone), isFalse);
  });

  test('unreachable and protocol failures have readable errors', () async {
    t.failWith('unreachable');
    await c.connectWithPin(phone, '000000');
    expect(c.error, contains('not reachable'));
    t.failWith('protocol');
    await c.connectWithPin(phone, '000000');
    expect(c.error, contains('invalid response'));
  });

  test('camera_unavailable failure is described and keeps remembered token',
      () async {
    await remembered.save('dev-1', 'tok', 'sec');
    t.failWith('camera_unavailable');
    await c.connectRemembered(phone);
    expect(c.error, contains('could not open its camera'));
    expect(c.isRemembered(phone), isTrue);
  });

  test('busy failure is described', () async {
    t.failWith('busy');
    await c.connectWithPin(phone, '000000');
    expect(c.error, contains('another PC'));
  });

  test('save warning is set when the grant could not be persisted',
      () async {
    final c2 = PcController(
        transport: t,
        discovery: _Discovery(),
        remembered: RememberedPhones(_FailingStore()));
    await c2.connectWithPin(phone, '123456', remember: true);
    t.emitGrant(id: 'tok', secret: 'sec');
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(c2.saveWarning, contains('remember this PC'));
    c2.dispose();
  });

  test('rejections are described and phones are mirrored', () async {
    final d = _Discovery();
    final c2 =
        PcController(transport: t, discovery: d, remembered: remembered);
    d.c.add([phone]);
    t.emitRejection('unsupported_mode');
    await Future<void>.delayed(Duration.zero);
    expect(c2.phones, [phone]);
    expect(c2.error, contains('camera'));
    c2.dispose();
  });

  test('no notifications after dispose', () async {
    var n = 0;
    c.addListener(() => n++);
    c.dispose();
    t.emitState(TransportState.reconnecting);
    await Future<void>.delayed(Duration.zero);
    expect(n, 0);
  });
}

class _ThrowingTransport extends FakeReceiverTransport {
  @override
  Future<void> requestSettings(StreamSettings s) async =>
      throw StateError('channel closed');
}

class _FailingStore implements KeyValueStore, WriteErrorSource {
  final _m = <String, String>{};
  @override
  Object? get lastWriteError => 'disk full';
  @override
  String? read(String key) => _m[key];
  @override
  Future<void> write(String key, String value) async => _m[key] = value;
}
