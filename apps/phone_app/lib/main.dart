import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pcphonecam_core/pcphonecam_core.dart';
import 'package:pcphonecam_core/webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'advertiser.dart';
import 'camera_capabilities_source.dart';
import 'foreground.dart';
import 'home_screen.dart';
import 'phone_controller.dart';
import 'prefs_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AndroidForegroundController.init();
  await [Permission.camera, Permission.microphone, Permission.notification]
      .request();

  final prefs = await SharedPreferences.getInstance();
  final kv = SharedPrefsKeyValueStore(prefs);
  var deviceId = prefs.getString('device_id');
  if (deviceId == null) {
    deviceId = const Uuid().v4();
    await prefs.setString('device_id', deviceId);
  }

  final pin = PinService();
  final trusted = TrustedStore(kv);
  final caps = PlatformCameraCapabilitiesSource();
  final transport = WebRtcSenderTransport(
    pin: pin,
    trusted: trusted,
    loadCapabilities: caps.load,
    // WebRTC tags frames with a rotation that follows the screen; the desktop
    // renderer squeezes 90°-tagged frames into the unrotated size, losing
    // half the resolution. Send the sensor image as is (upright for a phone
    // on its side, top left); the Orientation setting rotates on the PC.
    prepareVideoTrack: (id) => const MethodChannel('dev.pcphonecam/device')
        .invokeMethod<void>('sendUnrotated', {'trackId': id}),
  );
  final controller = PhoneController(
    transport: transport,
    pin: pin,
    trusted: trusted,
    capabilities: caps,
    advertiser: NsdAdvertiser(),
    deviceId: deviceId,
    deviceName: await _deviceName(deviceId),
    foreground: AndroidForegroundController(),
    ensurePermissions: () async {
      final cam = await Permission.camera.request();
      final mic = await Permission.microphone.request();
      return PermissionResult(camera: cam.isGranted, microphone: mic.isGranted);
    },
  );
  runApp(MaterialApp(
    title: 'PCPhoneCam',
    theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
    darkTheme: ThemeData(
        colorSchemeSeed: Colors.indigo,
        brightness: Brightness.dark,
        useMaterial3: true),
    home: HomeScreen(controller: controller),
  ));
}

/// The phone's own name for discovery, falling back to a generic one.
Future<String> _deviceName(String deviceId) async {
  try {
    final raw = await const MethodChannel('dev.pcphonecam/device')
        .invokeMethod<String>('getDeviceName');
    final name = sanitizeDeviceName(raw ?? '');
    if (name.isNotEmpty) return name;
  } on PlatformException {
    // fall through
  }
  return 'PCPhoneCam ${deviceId.substring(0, 4)}';
}
