import 'dart:convert';
import 'dart:typed_data';

import 'package:nsd/nsd.dart' as nsd;
import 'package:pcphonecam_core/pcphonecam_core.dart';

abstract interface class Advertiser {
  Future<void> register(
      {required String name, required String deviceId, required int port});
  Future<void> unregister();
}

class NsdAdvertiser implements Advertiser {
  nsd.Registration? _reg;

  @override
  Future<void> register(
      {required String name, required String deviceId, required int port}) async {
    await unregister();
    _reg = await nsd.register(nsd.Service(
      name: name,
      type: serviceType,
      port: port,
      txt: {'id': Uint8List.fromList(utf8.encode(deviceId))},
    ));
  }

  @override
  Future<void> unregister() async {
    final r = _reg;
    _reg = null;
    if (r != null) await nsd.unregister(r);
  }
}
