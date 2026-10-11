import 'package:flutter_foreground_task/flutter_foreground_task.dart';

abstract interface class ForegroundController {
  Future<void> start();
  Future<void> stop();
}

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
  Future<void> start() async {
    final result = await FlutterForegroundTask.startService(
      notificationTitle: 'PCPhoneCam',
      notificationText: 'Streaming camera to your PC',
      serviceTypes: [
        ForegroundServiceTypes.camera,
        ForegroundServiceTypes.microphone,
      ],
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
