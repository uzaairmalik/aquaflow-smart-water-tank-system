// lib/models/ml_prediction.dart

import '../utils/server_time.dart';

// TODO(deprecated): QualityForecastPoint / qualityForecast24h are legacy.
// The live backend contract is a 1-step damped-persistence level forecast
// (see MLPrediction.nextStepLevel); it does not send a 24 h TDS/turbidity
// quality forecast. Do not repopulate this from predicted_level (tank level %)
// or quality_score -- those are not TDS ppm / turbidity NTU. Kept only so
// existing constructors/callers keep compiling; remove once no caller uses it.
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
      // Only genuine TDS/turbidity fields. Never fall back to
      // predicted_level (level %) or quality_score (unitless score).
      predictedTds: double.tryParse(
            (json['predicted_tds'] ?? json['tds'] ?? 0).toString(),
          ) ??
          0.0,
      predictedTurbidity: double.tryParse(
            (json['predicted_turbidity'] ?? json['turbidity'] ?? 0).toString(),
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

  /// Next-step (1-step, ~9 s at 9 s cadence) damped-persistence forecast of
  /// tank level %, from `next_step_forecast.predicted_level`. Null when the
  /// backend sent no live next-step forecast (e.g. stale/unavailable).
  final double? nextStepLevel;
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
    this.nextStepLevel,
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

    // Prefer the backend's display name ("Damped Persistence (k=0.70)")
    // over the version slug ("damped-persistence-k0.70"). LSTM/LR are
    // shadow/research only and must not be named as the live model.
    String? nonEmpty(Object? value) {
      final text = value?.toString().trim();
      return (text == null || text.isEmpty) ? null : text;
    }

    final modelName = nonEmpty(json['prediction_model_name']) ??
        nonEmpty(json['model_used']) ??
        nonEmpty(metrics?['model_version']) ??
        nonEmpty(metrics?['training_data_source']) ??
        'Damped Persistence + Isolation Forest (shadow)';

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

    // Legacy field only: parse it if a backend ever sends genuine
    // TDS/turbidity points, but never fabricate a 24 h quality forecast
    // from the current reading when it is absent (the live contract has
    // no such forecast). Empty means "not provided".
    final forecastRaw = json['quality_forecast_24h'];
    final List<QualityForecastPoint> forecast = forecastRaw is List
        ? forecastRaw
            .whereType<Map>()
            .map((p) => QualityForecastPoint.fromJson(
                Map<String, dynamic>.from(p)))
            .toList()
        : const <QualityForecastPoint>[];

    // Live forecast: 1-step damped persistence. anomaly_score may be null
    // and is intentionally not parsed here (envelope flag drives the UI).
    final nextStepRaw = json['next_step_forecast'];
    double? nextStepLevelVal;
    if (nextStepRaw is Map) {
      nextStepLevelVal = _toDouble(nextStepRaw['predicted_level']);
    }
    if (nextStepLevelVal == null) {
      // 1-step alias kept by the backend for older consumers.
      final aliasRaw = json['quality_forecast_54s'];
      if (aliasRaw is List && aliasRaw.isNotEmpty && aliasRaw.first is Map) {
        nextStepLevelVal =
            _toDouble((aliasRaw.first as Map)['predicted_level']);
      }
    }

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
      nextStepLevel: nextStepLevelVal,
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
