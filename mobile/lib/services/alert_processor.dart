// lib/services/alert_processor.dart
// Central processing and deduplication engine for backend alert rows.
// Used by Foreground Service, WorkManager, and in-app polling.

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/app_notification.dart';
import '../models/backend_alert.dart';
import 'notification_service.dart';

class AlertProcessor {
  static const String lastNotifiedAlertIdKey = 'last_notified_alert_id';
  static const String lastAnomalyAlertTimeKey = 'last_anomaly_alert_time';
  static const int anomalyCooldownMs = 30 * 1000; // 30 s for the 60% demo; consider a longer anti-spam cooldown for the final

  /// Processes a list of backend alerts from GET /api/alerts.
  /// Deduplicates against persisted last_notified_alert_id.
  /// Handles first-run baseline initialization, ANOMALY rate-limits,
  /// and triggers notifications.
  static Future<int> processAlerts(
    List<BackendAlert> alerts, {
    bool isForegroundUi = false,
  }) async {
    if (alerts.isEmpty) return 0;

    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();

    // 1. First-run check: if no stored baseline exists, set it to the max id and DO NOT notify.
    if (!prefs.containsKey(lastNotifiedAlertIdKey)) {
      int maxId = 0;
      for (final a in alerts) {
        if (a.id > maxId) maxId = a.id;
      }
      await prefs.setInt(lastNotifiedAlertIdKey, maxId);
      debugPrint('AquaFlow AlertProcessor: Initialized baseline to max alert id $maxId (no notifications sent).');
      return 0;
    }

    int lastNotifiedId = prefs.getInt(lastNotifiedAlertIdKey) ?? 0;
    debugPrint('AquaFlow AlertProcessor: Checking ${alerts.length} alerts against baseline $lastNotifiedId');

    // 2. Sort alerts ascending by ID to process and advance chronologically
    final sorted = List<BackendAlert>.from(alerts)
      ..sort((a, b) => a.id.compareTo(b.id));

    int notificationsSent = 0;

    for (final alert in sorted) {
      if (alert.id <= lastNotifiedId) {
        continue;
      }

      // Ignore resolved alerts
      if (alert.resolved == 1) {
        debugPrint('AquaFlow AlertProcessor: Skipping resolved alert ${alert.id}');
        if (alert.id > lastNotifiedId) {
          lastNotifiedId = alert.id;
          await prefs.setInt(lastNotifiedAlertIdKey, lastNotifiedId);
        }
        continue;
      }

      final isAnomaly = alert.alertType.toUpperCase() == 'ANOMALY';

      if (isAnomaly) {
        // Skip junk sensor disconnected data (tds 0, level 0, turbidity 0)
        if (alert.isJunkSensorData) {
          debugPrint('AquaFlow AlertProcessor: Skipping junk ANOMALY alert ${alert.id} (all zero values)');
          if (alert.id > lastNotifiedId) {
            lastNotifiedId = alert.id;
            await prefs.setInt(lastNotifiedAlertIdKey, lastNotifiedId);
          }
          continue;
        }

        // Anomaly 10-minute rate limit
        final lastAnomalyTime = prefs.getInt(lastAnomalyAlertTimeKey) ?? 0;
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (lastAnomalyTime > 0 && (nowMs - lastAnomalyTime) < anomalyCooldownMs) {
          debugPrint('AquaFlow AlertProcessor: Suppressing ANOMALY alert ${alert.id} — within 10min rate limit');
          if (alert.id > lastNotifiedId) {
            lastNotifiedId = alert.id;
            await prefs.setInt(lastNotifiedAlertIdKey, lastNotifiedId);
          }
          continue;
        }

        // Anomaly allowed, update timestamp
        await prefs.setInt(lastAnomalyAlertTimeKey, nowMs);
      }

      // Derive title & body from alert_type, message, and readings
      final title = buildTitle(alert);
      final body = buildBody(alert);

      debugPrint('AquaFlow AlertProcessor: Firing notification for alert ${alert.id}: "$title" - "$body"');

      // Post Android system notification
      final historyKey = 'alert:${alert.id}';
      await NotificationService.showSystemNotification(
        title: title,
        body: body,
        type: alert.alertType,
        notificationId: alert.id,
        // Notification Center history entry with the alert's context
        recordKey: historyKey,
        source: NotificationSource.alert,
        alertId: alert.id,
        severity: alert.severity,
        eventTimestamp: alert.timestamp.isEmpty ? null : alert.timestamp,
        readings: alert.isJunkSensorData
            ? const {}
            : {
                'tds': alert.tds,
                'turbidity': alert.turbidity,
                'waterLevel': alert.waterLevel,
                'temperature': alert.temperature,
              },
      );

      // If app is currently active in foreground, also show in-app banner
      if (isForegroundUi) {
        NotificationService.showInAppAlertBanner(
          title: title,
          body: body,
          type: alert.alertType,
          notificationKey: historyKey,
        );
      }

      // Also forward to main isolate if running inside background TaskHandler
      try {
        FlutterForegroundTask.sendDataToMain({
          'type': 'alert',
          'title': title,
          'body': body,
          'alertType': alert.alertType,
          'key': historyKey,
        });
      } catch (_) {}

      notificationsSent++;

      // Advance persisted last_notified_alert_id
      if (alert.id > lastNotifiedId) {
        lastNotifiedId = alert.id;
        await prefs.setInt(lastNotifiedAlertIdKey, lastNotifiedId);
      }
    }

    return notificationsSent;
  }

  /// Builds a descriptive alert title
  static String buildTitle(BackendAlert alert) {
    final type = alert.alertType.toUpperCase();
    if (type.contains('TDS')) {
      return '⚠️ High TDS Alert';
    } else if (type.contains('TURBIDITY')) {
      return '⚠️ High Turbidity Alert';
    } else if (type.contains('LEVEL_LOW') || type.contains('LOW_LEVEL')) {
      return '⚠️ Low Water Level Alert';
    } else if (type.contains('LEVEL_HIGH') || type.contains('OVERFLOW')) {
      return '💧 Tank Full / Overflow Notice';
    } else if (type.contains('DRY_RUN')) {
      return '⚠️ Pump Dry Run Warning';
    } else if (type.contains('ANOMALY')) {
      return '⚠️ Sensor Anomaly Detected';
    } else {
      return 'AquaFlow Alert: ${alert.alertType.replaceAll('_', ' ')}';
    }
  }

  /// Builds a concise and informative alert body
  static String buildBody(BackendAlert alert) {
    final type = alert.alertType.toUpperCase();
    if (type.contains('TDS')) {
      if (alert.tds > 0) {
        return 'High TDS: ${alert.tds.toStringAsFixed(1)} ppm';
      }
    } else if (type.contains('TURBIDITY')) {
      if (alert.turbidity > 0) {
        return 'Water clarity poor: ${alert.turbidity.toStringAsFixed(1)} NTU';
      }
    } else if (type.contains('LEVEL_LOW') || type.contains('LOW_LEVEL')) {
      if (alert.waterLevel > 0) {
        return 'Water level low: ${alert.waterLevel.toStringAsFixed(0)}%';
      }
    } else if (type.contains('LEVEL_HIGH') || type.contains('OVERFLOW')) {
      if (alert.waterLevel > 0) {
        return 'Water level high: ${alert.waterLevel.toStringAsFixed(0)}%';
      }
    }

    if (alert.message.isNotEmpty) {
      return alert.message;
    }

    return 'Severity: ${alert.severity}. Immediate check advised.';
  }
}
