// lib/services/alert_monitor_service.dart
// Android Foreground Service for real-time 30-second alert polling.
// Operates reliably in foreground, background, swiped away, and screen off.

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/theme_config.dart';
import 'api_service.dart';
import 'alert_processor.dart';

// Top-level entry point callback for the background isolate
@pragma('vm:entry-point')
void startAlertMonitorCallback() {
  FlutterForegroundTask.setTaskHandler(AlertMonitorTaskHandler());
}

/// TaskHandler running in the foreground service isolate
class AlertMonitorTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    debugPrint('AquaFlow FG Service: TaskHandler initialized (starter: $starter)');
    // Immediate first poll
    await _pollAlerts();
  }

  @override
  Future<void> onRepeatEvent(DateTime timestamp) async {
    debugPrint('AquaFlow FG Service: Polling /api/alerts at $timestamp');
    await _pollAlerts();
  }

  Future<void> _pollAlerts() async {
    try {
      final alerts = await ApiService.getAlerts();
      await AlertProcessor.processAlerts(alerts, isForegroundUi: false);
    } catch (e) {
      debugPrint('AquaFlow FG Service: Polling error: $e');
    }
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    debugPrint('AquaFlow FG Service: TaskHandler destroyed (isTimeout: $isTimeout)');
  }
}

class AlertMonitorService {
  static const String liveBgMonitoringKey = 'live_bg_monitoring_enabled';
  static bool _initialized = false;

  /// Initialize foreground service configuration
  static void init() {
    if (_initialized) return;

    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'aquaflow_monitoring',
        channelName: 'AquaFlow Monitoring',
        channelDescription: 'Ongoing background water tank monitoring service',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
        enableVibration: false,
        playSound: false,
        showWhen: false,
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(30000), // 30 seconds
        autoRunOnBoot: true,
        autoRunOnMyPackageReplaced: true,
        allowWakeLock: true,
        allowWifiLock: true,
        allowAutoRestart: true,
        stopWithTask: false, // Must NOT stop when task is swiped away from recents!
      ),
    );

    _initialized = true;
    debugPrint('AquaFlow: AlertMonitorService configured');
  }

  /// Start foreground monitoring service if enabled in settings
  static Future<bool> startMonitoring() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final bool isEnabled = prefs.getBool(liveBgMonitoringKey) ?? true;

      if (!isEnabled) {
        debugPrint('AquaFlow: Live background monitoring is toggled OFF by user');
        return false;
      }

      init();

      final bool isRunning = await FlutterForegroundTask.isRunningService;
      if (isRunning) {
        debugPrint('AquaFlow FG Service is already running');
        return true;
      }

      final result = await FlutterForegroundTask.startService(
        serviceId: 256,
        notificationTitle: 'AquaFlow Monitoring',
        notificationText: 'AquaFlow monitoring active',
        notificationIcon: null,
        serviceTypes: [ForegroundServiceTypes.dataSync],
        callback: startAlertMonitorCallback,
      );

      debugPrint('AquaFlow FG Service started: $result');
      return result is ServiceRequestSuccess;
    } catch (e, stack) {
      debugPrint('AquaFlow FG Service start failed: $e\n$stack');
      return false;
    }
  }

  /// Stop foreground monitoring service (e.g. on user logout or toggle off)
  static Future<bool> stopMonitoring() async {
    try {
      final bool isRunning = await FlutterForegroundTask.isRunningService;
      if (!isRunning) return true;

      final result = await FlutterForegroundTask.stopService();
      debugPrint('AquaFlow FG Service stopped: $result');
      return result is ServiceRequestSuccess;
    } catch (e) {
      debugPrint('AquaFlow FG Service stop error: $e');
      return false;
    }
  }

  /// Toggle setting and start/stop service accordingly
  static Future<void> setEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(liveBgMonitoringKey, enabled);

    if (enabled) {
      await startMonitoring();
    } else {
      await stopMonitoring();
    }
  }

  /// Prompt user once for battery optimization exemption with explanatory dialog
  static Future<void> promptBatteryOptimizationIfNeeded(BuildContext context) async {
    if (!Platform.isAndroid) return;

    try {
      final isIgnoring = await FlutterForegroundTask.isIgnoringBatteryOptimizations;
      if (isIgnoring) return;

      final prefs = await SharedPreferences.getInstance();
      final alreadyPrompted = prefs.getBool('battery_exemption_prompted') ?? false;
      if (alreadyPrompted) return;

      if (!context.mounted) return;

      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.battery_saver_rounded, color: AquaFlowColors.primaryTeal),
              SizedBox(width: 10),
              Text('Background Monitoring', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
          content: const Text(
            'To ensure AquaFlow delivers critical water tank alerts (TDS, overflow, low level) within 30 seconds when the app is in the background or the screen is off, please exempt AquaFlow from Android battery restrictions.',
            style: TextStyle(fontSize: 14),
          ),
          actions: [
            TextButton(
              onPressed: () {
                prefs.setBool('battery_exemption_prompted', true);
                Navigator.of(ctx).pop();
              },
              child: const Text('Later', style: TextStyle(color: Colors.grey)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AquaFlowColors.primaryTeal,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () async {
                prefs.setBool('battery_exemption_prompted', true);
                Navigator.of(ctx).pop();
                await FlutterForegroundTask.requestIgnoreBatteryOptimization();
              },
              child: const Text('Enable'),
            ),
          ],
        ),
      );
    } catch (e) {
      debugPrint('AquaFlow: Battery exemption prompt warning: $e');
    }
  }
}
