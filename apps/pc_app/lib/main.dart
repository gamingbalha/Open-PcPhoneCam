import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pcphonecam_core/webrtc.dart';
import 'package:pc_app/connect_screen.dart';
import 'package:pc_app/discovery_service.dart';
import 'package:pc_app/file_store.dart';
import 'package:pc_app/pc_controller.dart';
import 'package:pc_app/remembered_phones.dart';
import 'package:pc_app/viewer_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = await getApplicationSupportDirectory();
  final store = JsonFileStore(File('${dir.path}/pcphonecam.json'));
  final controller = PcController(
    transport: WebRtcReceiverTransport(),
    discovery: MdnsDiscoveryService(),
    remembered: RememberedPhones(store),
  );
  runApp(_App(controller: controller));
}

class _App extends StatefulWidget {
  const _App({required this.controller});
  final PcController controller;
  @override
  State<_App> createState() => _AppState();
}

class _AppState extends State<_App> {
  bool _viewing = false;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PCPhoneCam',
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      darkTheme: ThemeData(
          colorSchemeSeed: Colors.indigo,
          brightness: Brightness.dark,
          useMaterial3: true),
      home: _viewing
          ? ViewerScreen(
              controller: widget.controller,
              onClosed: () => setState(() => _viewing = false))
          : ConnectScreen(
              controller: widget.controller,
              onConnected: () => setState(() => _viewing = true)),
    );
  }
}
