class Prediction {
  final double hoursUntilEmpty;
  final double usageRatePercentPerHour;
  final String recommendedPumpOnTime;
  final int estimatedFillMinutes;
  final List<QualityForecast> qualityForecast;
  final bool anomalyDetected;
  final String? anomalyReason;
  final String modelVersion;
  final double modelAccuracy;
  final DateTime lastTrained;

  Prediction({
    required this.hoursUntilEmpty,
    required this.usageRatePercentPerHour,
    required this.recommendedPumpOnTime,
    required this.estimatedFillMinutes,
    required this.qualityForecast,
    required this.anomalyDetected,
    this.anomalyReason,
    required this.modelVersion,
    required this.modelAccuracy,
    required this.lastTrained,
  });

  factory Prediction.fromJson(Map<String, dynamic> json) {
    final metrics = json['model_metrics'] as Map<String, dynamic>?;
    
    final hours = (json['hours_until_empty'] ?? json['tank_empty_in_hours'] ?? 0).toDouble();
    final fillMins = json['fill_minutes'] ?? json['estimated_fill_duration_minutes'] ?? 45;
    final forecastList = json['quality_forecast'] ?? json['quality_forecast_24h'] as List?;
    final reason = json['anomaly_reason'] ?? json['anomaly_details'];
    
    String version = 'LSTM v1.0';
    double accuracy = 0.8;
    DateTime trained = DateTime.now();
    
    if (metrics != null) {
      version = metrics['model_version'] ?? version;
      accuracy = (metrics['r2_score'] ?? metrics['model_accuracy'] ?? 0.8).toDouble();
      trained = DateTime.tryParse(metrics['last_trained'] ?? '') ?? trained;
    } else {
      version = json['model_version'] ?? version;
      accuracy = (json['model_accuracy'] ?? accuracy).toDouble();
      trained = DateTime.tryParse(json['last_trained'] ?? '') ?? trained;
    }
    
    return Prediction(
      hoursUntilEmpty: hours,
      usageRatePercentPerHour: (json['usage_rate'] ?? 2.1).toDouble(),
      recommendedPumpOnTime: json['recommended_pump_time'] ?? '',
      estimatedFillMinutes: fillMins is num ? fillMins.toInt() : 45,
      qualityForecast: forecastList
              ?.map((e) => QualityForecast.fromJson(e))
              .toList() ??
          [],
      anomalyDetected: json['anomaly_detected'] ?? false,
      anomalyReason: reason,
      modelVersion: version,
      modelAccuracy: accuracy,
      lastTrained: trained,
    );
  }

  String get formattedCountdown {
    final hours = hoursUntilEmpty.floor();
    final minutes = ((hoursUntilEmpty - hours) * 60).round();
    return '${hours}h ${minutes}m';
  }

  bool get isUrgent => hoursUntilEmpty < 1;
}

class QualityForecast {
  final DateTime timestamp;
  final double predictedTds;
  final double predictedTurbidity;

  QualityForecast({
    required this.timestamp,
    required this.predictedTds,
    required this.predictedTurbidity,
  });

  factory QualityForecast.fromJson(Map<String, dynamic> json) {
    DateTime ts;
    if (json.containsKey('timestamp')) {
      ts = DateTime.tryParse(json['timestamp'] ?? '') ?? DateTime.now();
    } else if (json.containsKey('hour')) {
      ts = DateTime.now().add(Duration(hours: (json['hour'] as num).toInt()));
    } else {
      ts = DateTime.now();
    }
    
    return QualityForecast(
      timestamp: ts,
      predictedTds: (json['predicted_tds'] ?? json['tds'] ?? 0).toDouble(),
      predictedTurbidity: (json['predicted_turbidity'] ?? json['turbidity'] ?? 0).toDouble(),
    );
  }
}