// lib/services/background_poll_service.dart
// Fallback background sensor polling service using WorkManager.
// Runs periodically (every ~15 minutes) as an OS-level fallback.
// Uses the SAME alert-id logic and shared last_notified_alert_id as AlertMonitorService.

import 'package:flutter/foundation.dart';
import 'package:workmanager/workmanager.dart';
import 'api_service.dart';
import 'alert_processor.dart';

// Unique task name for WorkManager
const String backgroundPollTaskName = 'aquaflow_background_alert_poll';
const String backgroundPollTaskTag = 'aquaflow_bg_poll';

/// Top-level callback dispatcher for WorkManager — MUST be top-level function.
/// Called by the Android OS periodically.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    try {
      debugPrint('AquaFlow WM Fallback: Task "$taskName" started');

      // Fetch alerts from backend API
      final alerts = await ApiService.getAlerts();

      // Process and deduplicate against shared last_notified_alert_id
      final count = await AlertProcessor.processAlerts(alerts, isForegroundUi: false);
      debugPrint('AquaFlow WM Fallback: Processed ${alerts.length} alerts, notified $count');

      return Future.value(true);
    } catch (e) {
      debugPrint('AquaFlow WM Fallback: Task error: $e');
      return Future.value(true);
    }
  });
}

class BackgroundPollService {
  /// Initializes the WorkManager fallback polling task.
  static Future<void> initialize() async {
    try {
      await Workmanager().initialize(
        callbackDispatcher,
      );

      // Register periodic task every 15 minutes (minimum WorkManager interval)
      await Workmanager().registerPeriodicTask(
        'aquaflow_periodic_alert_poll',
        backgroundPollTaskName,
        tag: backgroundPollTaskTag,
        frequency: const Duration(minutes: 15),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        constraints: Constraints(
          networkType: NetworkType.connected,
        ),
      );

      debugPrint('AquaFlow WM Fallback: WorkManager periodic fallback registered');
    } catch (e) {
      debugPrint('AquaFlow WM Fallback: Initialization error: $e');
    }
  }

  /// Cancels all WorkManager tasks.
  static Future<void> cancelAll() async {
    try {
      await Workmanager().cancelAll();
      debugPrint('AquaFlow WM Fallback: Cancelled all tasks');
    } catch (e) {
      debugPrint('AquaFlow WM Fallback: Error cancelling tasks: $e');
    }
  }
}
