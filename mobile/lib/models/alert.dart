enum AlertType {
  lowWater,
  tankFull,
  tdsWarning,
  turbidityAlert,
  anomalyDetected,
  motorProtection,
}

enum AlertPriority { high, critical }

class Alert {
  final String id;
  final AlertType type;
  final String title;
  final String body;
  final AlertPriority priority;
  final DateTime timestamp;
  final bool read;

  Alert({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.priority,
    required this.timestamp,
    this.read = false,
  });

  factory Alert.fromJson(Map<String, dynamic> json) {
    String title = json['title'] ?? '';
    if (title.isEmpty) {
      final t = json['type'] ?? '';
      if (t == 'level') {
        title = 'Water Level Alert';
      } else if (t == 'quality') title = 'Water Quality Alert';
      else if (t == 'pump') title = 'Pump Status Alert';
      else title = 'AquaFlow Notification';
    }
    
    final priority = (json['priority'] == 'critical' || json['severity'] == 'critical') 
        ? AlertPriority.critical 
        : AlertPriority.high;
        
    return Alert(
      id: (json['id'] ?? '').toString(),
      type: _parseAlertType(json['type'], json['message']),
      title: title,
      body: json['body'] ?? json['message'] ?? '',
      priority: priority,
      timestamp: DateTime.tryParse(json['timestamp'] ?? '') ?? DateTime.now(),
      read: json['read'] ?? false,
    );
  }

  static AlertType _parseAlertType(String? type, String? message) {
    if (type == null) return AlertType.lowWater;
    
    // Check original types first
    switch (type) {
      case 'low_water':
        return AlertType.lowWater;
      case 'tank_full':
        return AlertType.tankFull;
      case 'tds_warning':
        return AlertType.tdsWarning;
      case 'turbidity_alert':
        return AlertType.turbidityAlert;
      case 'anomaly':
        return AlertType.anomalyDetected;
      case 'motor_protection':
        return AlertType.motorProtection;
    }
    
    // Map simplified web types: 'level', 'quality', 'pump'
    final msg = (message ?? '').toLowerCase();
    if (type == 'level') {
      if (msg.contains('full')) return AlertType.tankFull;
      return AlertType.lowWater;
    }
    if (type == 'quality') {
      if (msg.contains('turbidity') || msg.contains('clear') || msg.contains('cloudy')) {
        return AlertType.turbidityAlert;
      }
      return AlertType.tdsWarning;
    }
    if (type == 'pump') {
      return AlertType.motorProtection;
    }
    
    return AlertType.lowWater;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'type': type.name,
      'title': title,
      'body': body,
      'priority': priority.name,
      'timestamp': timestamp.toIso8601String(),
      'read': read,
    };
  }

  Alert copyWith({bool? read}) {
    return Alert(
      id: id,
      type: type,
      title: title,
      body: body,
      priority: priority,
      timestamp: timestamp,
      read: read ?? this.read,
    );
  }
}