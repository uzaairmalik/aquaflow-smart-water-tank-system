// lib/models/app_notification.dart
// One entry in the in-app Notification Center history.

/// Where a notification came from.
enum NotificationSource {
  /// A backend alert row from GET /api/alerts (foreground service, WorkManager
  /// or the in-app resume check).
  alert,

  /// A Firebase Cloud Messaging push.
  push,

  /// Anything else raised locally by the app.
  app;

  static NotificationSource fromName(String? name) {
    return NotificationSource.values.firstWhere(
      (s) => s.name == name,
      orElse: () => NotificationSource.app,
    );
  }
}

/// Broad category used for the icon, colour and the screen to open.
enum NotificationCategory {
  quality,  // TDS / turbidity / water quality
  level,    // low or high water level, overflow, tank full
  pump,     // pump / dry-run / control
  anomaly,  // ML / sensor anomaly
  general;

  static NotificationCategory fromType(String? type) {
    final t = (type ?? '').toLowerCase();
    if (t.contains('tds') || t.contains('turbidity') || t.contains('quality')) {
      return NotificationCategory.quality;
    }
    if (t.contains('pump') || t.contains('dry_run') || t.contains('control')) {
      return NotificationCategory.pump;
    }
    if (t.contains('level') || t.contains('overflow') || t.contains('tank')) {
      return NotificationCategory.level;
    }
    if (t.contains('anomaly') || t.contains('prediction')) {
      return NotificationCategory.anomaly;
    }
    return NotificationCategory.general;
  }
}

class AppNotification {
  /// Stable de-duplication key, e.g. `alert:123` or `push:<messageId>`.
  final String key;
  final String title;
  final String body;

  /// Raw type string (backend `alert_type` or FCM `data.type`).
  final String type;
  final DateTime receivedAt;
  final NotificationSource source;

  /// Backend alert id when the notification came from (or references) an alert.
  final int? alertId;
  final String? severity;

  /// Server timestamp of the alert, as sent by the backend.
  final String? eventTimestamp;

  /// Sensor snapshot attached to the alert (tds, turbidity, waterLevel, temperature).
  final Map<String, double> readings;

  /// Android notification id used in the system tray (to clear it when read).
  final int? systemNotificationId;

  const AppNotification({
    required this.key,
    required this.title,
    required this.body,
    required this.type,
    required this.receivedAt,
    required this.source,
    this.alertId,
    this.severity,
    this.eventTimestamp,
    this.readings = const {},
    this.systemNotificationId,
  });

  NotificationCategory get category => NotificationCategory.fromType(type);

  bool get isCritical {
    final s = (severity ?? '').toLowerCase();
    return s == 'critical' || s == 'high' || s == 'danger';
  }

  Map<String, dynamic> toJson() => {
        'key': key,
        'title': title,
        'body': body,
        'type': type,
        'receivedAt': receivedAt.toIso8601String(),
        'source': source.name,
        if (alertId != null) 'alertId': alertId,
        if (severity != null) 'severity': severity,
        if (eventTimestamp != null) 'eventTimestamp': eventTimestamp,
        if (readings.isNotEmpty) 'readings': readings,
        if (systemNotificationId != null) 'systemNotificationId': systemNotificationId,
      };

  /// Returns null for malformed entries so one bad record never breaks the list.
  static AppNotification? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final key = raw['key']?.toString();
    final receivedAt = DateTime.tryParse(raw['receivedAt']?.toString() ?? '');
    if (key == null || key.isEmpty || receivedAt == null) return null;

    final readings = <String, double>{};
    final rawReadings = raw['readings'];
    if (rawReadings is Map) {
      rawReadings.forEach((k, v) {
        final d = v is num ? v.toDouble() : double.tryParse(v.toString());
        if (d != null) readings[k.toString()] = d;
      });
    }

    return AppNotification(
      key: key,
      title: raw['title']?.toString() ?? 'AquaFlow Alert',
      body: raw['body']?.toString() ?? '',
      type: raw['type']?.toString() ?? 'general',
      receivedAt: receivedAt,
      source: NotificationSource.fromName(raw['source']?.toString()),
      alertId: int.tryParse(raw['alertId']?.toString() ?? ''),
      severity: raw['severity']?.toString(),
      eventTimestamp: raw['eventTimestamp']?.toString(),
      readings: readings,
      systemNotificationId: int.tryParse(raw['systemNotificationId']?.toString() ?? ''),
    );
  }
}
