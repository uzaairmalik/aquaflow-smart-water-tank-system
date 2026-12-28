class SensorReading {
  final double waterLevel;
  final double tds;
  final double turbidity;
  final bool pumpOn;
  final DateTime timestamp;

  SensorReading({
    required this.waterLevel,
    required this.tds,
    required this.turbidity,
    required this.pumpOn,
    required this.timestamp,
  });

  factory SensorReading.fromJson(Map<String, dynamic> json) {
    // 1. Check if nested under 'sensors' (e.g. from /current)
    final sensors = json['sensors'] as Map<String, dynamic>?;
    if (sensors != null) {
      return SensorReading(
        waterLevel: (sensors['water_level'] ?? 0).toDouble(),
        tds: (sensors['tds_ppm'] ?? sensors['tds'] ?? 0).toDouble(),
        turbidity: (sensors['turbidity_ntu'] ?? sensors['turbidity'] ?? 0).toDouble(),
        pumpOn: sensors['pump_state'] ?? sensors['pump_on'] ?? false,
        timestamp: DateTime.tryParse(json['timestamp'] ?? '') ?? DateTime.now(),
      );
    }
    
    // 2. Otherwise parse from root (e.g. from history list or direct backend)
    final rawPump = json['pump_status'] ?? json['pump_on'] ?? json['pump_state'];
    bool pump = false;
    if (rawPump is bool) {
      pump = rawPump;
    } else if (rawPump is num) {
      pump = rawPump == 1;
    }
    
    return SensorReading(
      waterLevel: (json['water_level'] ?? 0).toDouble(),
      tds: (json['tds_ppm'] ?? json['tds'] ?? 0).toDouble(),
      turbidity: (json['turbidity_ntu'] ?? json['turbidity'] ?? 0).toDouble(),
      pumpOn: pump,
      timestamp: DateTime.tryParse(json['timestamp'] ?? '') ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'water_level': waterLevel,
      'tds': tds,
      'turbidity': turbidity,
      'pump_on': pumpOn,
      'timestamp': timestamp.toIso8601String(),
    };
  }

  String get tdsStatus {
    if (tds <= 300) return 'EXCELLENT';
    if (tds <= 500) return 'SAFE';
    if (tds <= 800) return 'CAUTION';
    return 'UNSAFE';
  }

  String get turbidityStatus {
    if (turbidity <= 1) return 'CRYSTAL CLEAR';
    if (turbidity <= 5) return 'CLEAR';
    if (turbidity <= 10) return 'HAZY';
    return 'CLOUDY';
  }
}