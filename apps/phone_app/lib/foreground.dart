import 'package:flutter_foreground_task/flutter_foreground_task.dart';

abstract interface class ForegroundController {
  /// Starts the foreground service. The microphone service type is only
  /// requested when [microphone] is true (RECORD_AUDIO granted): on Android 14+
  /// declaring it without the permission makes startForeground throw.
  Future<void> start({required bool microphone});
  Future<void> stop();
}

/// Camera is always declared; microphone only when permitted.
List<ForegroundServiceTypes> foregroundServiceTypes(
        {required bool microphone}) =>
    [
      ForegroundServiceTypes.camera,
      if (microphone) ForegroundServiceTypes.microphone,
    ];

class AndroidForegroundController implements ForegroundController {
  static void init() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'pcphonecam_stream',
        channelName: 'PCPhoneCam streaming',
        channelImportance: NotificationChannelImportance.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
  }

  @override
  Future<void> start({required bool microphone}) async {
    final result = await FlutterForegroundTask.startService(
      notificationTitle: 'PCPhoneCam',
      notificationText: 'Streaming camera to your PC',
      serviceTypes: foregroundServiceTypes(microphone: microphone),
    );
    if (result is ServiceRequestFailure) {
      throw StateError('Foreground service failed to start: ${result.error}');
    }
  }

  @override
  Future<void> stop() async {
    await FlutterForegroundTask.stopService();
  }
}
