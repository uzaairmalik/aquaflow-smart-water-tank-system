import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'services/notification_service.dart';
import 'services/notification_store.dart';
import 'services/background_poll_service.dart';
import 'services/alert_monitor_service.dart';
import 'app.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize communication port for foreground task
  FlutterForegroundTask.initCommunicationPort();

  // Configure foreground task options & channel (synchronous, no I/O)
  AlertMonitorService.init();

  // Listen for alert data sent from foreground task isolate to show in-app banner
  FlutterForegroundTask.addTaskDataCallback((data) {
    if (data is Map && data['type'] == 'alert') {
      // The foreground-service isolate just appended to the shared history.
      NotificationStore.notifyChanged();
      NotificationService.showInAppAlertBanner(
        title: data['title']?.toString() ?? 'AquaFlow Alert',
        body: data['body']?.toString() ?? '',
        type: data['alertType']?.toString(),
        notificationKey: data['key']?.toString(),
      );
    }
  });

  // Launch the app UI FIRST. Previously runApp waited for Firebase init,
  // the notification-permission prompt and the FCM token POST to the backend
  // (~7 s cold start on a sleeping Render server). The same setup still runs,
  // in the same order, right after the first frame.
  runApp(const AquaFlowApp());

  _initializeServicesInBackground();
}

Future<void> _initializeServicesInBackground() async {
  // Initialize native local notifications and channels
  await NotificationService.initializeLocalNotifications(handleLaunchTap: true);

  // Initialize Firebase and FCM setup
  try {
    await NotificationService.initialize();
  } catch (e, stack) {
    debugPrint('AquaFlow: NotificationService init warning: $e\n$stack');
  }

  // Initialize WorkManager background fallback polling
  BackgroundPollService.initialize().catchError((e, stack) {
    debugPrint('AquaFlow: BackgroundPollService init warning: $e\n$stack');
  });
}
