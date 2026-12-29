// lib/models/backend_alert.dart
// Data model representing an alert row from GET /api/alerts

class BackendAlert {
  final int id;
  final String alertType;
  final String message;
  final String severity;
  final int? readingId;
  final int isRead;
  final int resolved;
  final double tds;
  final double turbidity;
  final double waterLevel;
  final double temperature;
  final String timestamp;

  const BackendAlert({
    required this.id,
    required this.alertType,
    required this.message,
    required this.severity,
    this.readingId,
    required this.isRead,
    required this.resolved,
    required this.tds,
    required this.turbidity,
    required this.waterLevel,
    required this.temperature,
    required this.timestamp,
  });

  // Tolerant parsers: MySQL/Flask may serialise ints as strings, booleans as
  // true/false, or numbers as strings. A hard `as int?` cast would throw and
  // drop the WHOLE alert list (including DRY_RUN/OVERFLOW trips that gate the
  // pump relay). Well-typed payloads parse exactly as before.
  static int? _toInt(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is bool) return v ? 1 : 0;
    if (v is num) return v.toInt();
    final s = v.toString().trim().toLowerCase();
    if (s == 'true') return 1;
    if (s == 'false') return 0;
    return int.tryParse(s) ?? double.tryParse(s)?.toInt();
  }

  static double? _toDouble(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString().trim());
  }

  factory BackendAlert.fromJson(Map<String, dynamic> json) {
    return BackendAlert(
      id: _toInt(json['id']) ?? 0,
      alertType: json['alert_type']?.toString() ?? 'ALERT',
      message: json['message']?.toString() ?? '',
      severity: json['severity']?.toString() ?? 'warning',
      readingId: _toInt(json['reading_id']),
      isRead: _toInt(json['is_read']) ?? 0,
      resolved: _toInt(json['resolved']) ?? 0,
      tds: _toDouble(json['tds']) ?? 0.0,
      turbidity: _toDouble(json['turbidity']) ?? 0.0,
      waterLevel: _toDouble(json['water_level']) ?? 0.0,
      temperature: _toDouble(json['temperature']) ?? 0.0,
      timestamp: json['timestamp']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'alert_type': alertType,
      'message': message,
      'severity': severity,
      'reading_id': readingId,
      'is_read': isRead,
      'resolved': resolved,
      'tds': tds,
      'turbidity': turbidity,
      'water_level': waterLevel,
      'temperature': temperature,
      'timestamp': timestamp,
    };
  }

  /// True if this alert represents disconnected / invalid sensor junk
  bool get isJunkSensorData => tds == 0.0 && waterLevel == 0.0 && turbidity == 0.0;
}
