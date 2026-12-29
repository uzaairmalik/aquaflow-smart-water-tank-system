// lib/models/ml_prediction.dart

import '../utils/server_time.dart';

class QualityForecastPoint {
  final int hour;
  final double predictedTds;
  final double predictedTurbidity;

  QualityForecastPoint({
    required this.hour,
    required this.predictedTds,
    required this.predictedTurbidity,
  });

  factory QualityForecastPoint.fromJson(Map<String, dynamic> json) {
    return QualityForecastPoint(
      hour: int.tryParse((json['hour'] ?? 0).toString()) ?? 0,
      predictedTds: double.tryParse(
            (json['predicted_tds'] ?? json['tds'] ?? json['predicted_level'] ?? 0).toString(),
          ) ??
          0.0,
      predictedTurbidity: double.tryParse(
            (json['predicted_turbidity'] ?? json['turbidity'] ?? json['quality_score'] ?? 0).toString(),
          ) ??
          0.0,
    );
  }
}

class MLPrediction {
  final int id;
  final DateTime generatedAt;

  // Null means the backend sent no value. The UI must say so instead of
  // showing a substitute number.
  final double? hoursUntilEmpty;
  final int? minutesUntilEmpty;
  final String? pumpOnRecommendationTime;
  final int? estimatedFillDurationMinutes;
  final double? usageRatePercentPerHour;
  final List<QualityForecastPoint> qualityForecast24h;
  final bool anomalyDetected;
  final String? anomalyDescription;
  final String usagePatternNote;
  final String modelUsed;
  final double? modelMae;
  final String qualityTrend;

  /// The backend's own `stale` flag: the prediction may be freshly generated,
  /// but the sensor reading behind it ([readingTimestamp]) is old.
  final bool isSensorDataStale;
  final DateTime? readingTimestamp;

  MLPrediction({
    required this.id,
    required this.generatedAt,
    required this.hoursUntilEmpty,
    required this.minutesUntilEmpty,
    required this.pumpOnRecommendationTime,
    required this.estimatedFillDurationMinutes,
    required this.usageRatePercentPerHour,
    required this.qualityForecast24h,
    required this.anomalyDetected,
    this.anomalyDescription,
    required this.usagePatternNote,
    required this.modelUsed,
    required this.modelMae,
    required this.qualityTrend,
    this.isSensorDataStale = false,
    this.readingTimestamp,
  });

  factory MLPrediction.fromJson(Map<String, dynamic> json) {
    // Never fall back to the tank level here: it is a percentage, not hours.
    final rawMinutes = _toDouble(json['minutes_until_empty']);
    final hoursVal =
        _toDouble(json['hours_until_empty'] ?? json['tank_empty_in_hours']) ??
            (rawMinutes == null ? null : rawMinutes / 60);
    final minutesVal =
        (rawMinutes ?? (hoursVal == null ? null : hoursVal * 60))?.round();

    final anomaly = int.tryParse(
          (json['anomaly_flag'] ?? 0).toString(),
        ) ??
        (json['anomaly_detected'] == true ||
         (json['prediction']?.toString().toLowerCase().contains('anomaly') ?? false)
            ? 1
            : 0);

    final metrics = json['model_metrics'] as Map<String, dynamic>?;
    final modelMaeVal = _toDouble(json['model_mae'] ?? metrics?['mae']);

    final modelName = json['model_used']?.toString() ??
        metrics?['model_version']?.toString() ??
        metrics?['training_data_source']?.toString() ??
        'LSTM + Isolation Forest';

    final recPumpTime = (json['pump_on_recommendation_time'] ??
            json['recommended_pump_time'])
        ?.toString();

    final usageRate = _toDouble(
        json['usage_rate_percent_per_hour'] ?? json['usage_rate_per_hour']);

    final anomalyDesc = json['anomaly_description']?.toString() ??
        json['anomaly_message']?.toString();

    final qualityTrendStr = json['quality_trend']?.toString() ??
        json['risk_level']?.toString() ??
        'STABLE';

    final tds = double.tryParse((json['tds'] ?? 0).toString()) ?? 0.0;
    final turbidity = double.tryParse((json['turbidity'] ?? 0).toString()) ?? 0.0;

    final forecastRaw = json['quality_forecast_24h'];
    final List<QualityForecastPoint> forecast = forecastRaw is List
        ? forecastRaw
            .map((p) => QualityForecastPoint.fromJson(p as Map<String, dynamic>))
            .toList()
        : List.generate(
            24,
            (index) => QualityForecastPoint(
              hour: index + 1,
              predictedTds: tds,
              predictedTurbidity: turbidity,
            ),
          );

    return MLPrediction(
      id: int.tryParse((json['id'] ?? 0).toString()) ?? 0,
      generatedAt: parseServerTime(
            json['generated_at'] ?? json['updated'] ?? json['timestamp'],
          ) ??
          DateTime.now(),
      hoursUntilEmpty: hoursVal,
      minutesUntilEmpty: minutesVal,
      pumpOnRecommendationTime: recPumpTime,
      estimatedFillDurationMinutes:
          _toDouble(json['estimated_fill_duration_minutes'])?.round(),
      usageRatePercentPerHour: usageRate,
      qualityForecast24h: forecast,
      anomalyDetected: json['anomaly_detected'] == true ||
          anomaly == 1 ||
          (json['prediction']?.toString().toLowerCase().contains('anomaly') ?? false),
      anomalyDescription: anomalyDesc,
      usagePatternNote: (json['usage_pattern_note'] ?? 'Normal usage pattern').toString(),
      modelUsed: modelName,
      modelMae: modelMaeVal,
      qualityTrend: qualityTrendStr,
      isSensorDataStale: json['stale'] == true,
      readingTimestamp: parseServerTime(json['reading_timestamp']),
    );
  }

  static double? _toDouble(Object? raw) =>
      raw == null ? null : double.tryParse(raw.toString());

  String get timeUntilEmptyFormatted {
    final hours = hoursUntilEmpty;
    final minutes = minutesUntilEmpty;
    if (hours == null || minutes == null) return 'No estimate available';
    final h = hours.floor();
    final m = minutes - (h * 60);
    if (h <= 0) return '${m.abs()} mins';
    return '$h hrs ${m.abs()} mins';
  }
}
