// lib/models/sensor_reading.dart

import '../utils/server_time.dart';

class SensorReading {
  final int id;
  final DateTime timestamp;
  final double waterLevelPercent;
  final double tdsPpm;
  final double turbidityNtu;
  final bool pumpState;
  final int qualityScore;
  final double? temperatureCelsius;

  SensorReading({
    required this.id,
    required this.timestamp,
    required this.waterLevelPercent,
    required this.tdsPpm,
    required this.turbidityNtu,
    required this.pumpState,
    required this.qualityScore,
    this.temperatureCelsius,
  });

  static int _calculateQualityScore(double tds, double turbidity) {
    // Calculate TDS component (weight 50%)
    double tdsScore = 100.0;
    if (tds <= 300) {
      tdsScore = 100.0;
    } else if (tds <= 500) {
      // 300 to 500 ppm: score from 100 down to 70
      tdsScore = 100.0 - ((tds - 300) / 200.0) * 30.0;
    } else if (tds <= 800) {
      // 500 to 800 ppm: score from 70 down to 30
      tdsScore = 70.0 - ((tds - 500) / 300.0) * 40.0;
    } else {
      // > 800 ppm: score from 30 down to 0
      tdsScore = (30.0 - ((tds - 800) / 400.0) * 30.0).clamp(0.0, 30.0);
    }

    // Calculate Turbidity component (weight 50%)
    double turbScore = 100.0;
    if (turbidity <= 2.0) {
      turbScore = 100.0;
    } else if (turbidity <= 5.0) {
      // 2.0 to 5.0 NTU: score from 100 down to 80
      turbScore = 100.0 - ((turbidity - 2.0) / 3.0) * 20.0;
    } else if (turbidity <= 10.0) {
      // 5.0 to 10.0 NTU: score from 80 down to 40
      turbScore = 80.0 - ((turbidity - 5.0) / 5.0) * 40.0;
    } else {
      // > 10.0 NTU: score from 40 down to 0
      turbScore = (40.0 - ((turbidity - 10.0) / 10.0) * 40.0).clamp(0.0, 40.0);
    }

    final score = (tdsScore * 0.5 + turbScore * 0.5).round();
    return score.clamp(0, 100);
  }

  factory SensorReading.fromJson(Map<String, dynamic> json) {
    final anomaly = int.tryParse((json['anomaly_flag'] ?? 0).toString()) ?? 0;
    final waterLevel =
        double.tryParse((json['water_level'] ?? json['level_pct'] ?? 0).toString()) ?? 0.0;

    final tds = double.tryParse(
          (json['tds'] ?? json['tds_ppm'] ?? json['tds_raw'] ?? 0).toString(),
        ) ??
        0.0;
    final turbidity = double.tryParse(
          (json['turbidity'] ?? json['turbidity_ntu'] ?? json['turbidity_v'] ?? 0).toString(),
        ) ??
        0.0;

    final computedScore = _calculateQualityScore(tds, turbidity);

    // If the server provides a custom/calculated quality score, we prefer that,
    // unless it is a placeholder default of 100/87 (while TDS/turbidity are elevated).
    int finalScore;
    final serverScoreVal = json['quality_score'];
    if (serverScoreVal != null) {
      final parsedServerScore = int.tryParse(serverScoreVal.toString());
      if (parsedServerScore != null && parsedServerScore != 100 && parsedServerScore != 87) {
        finalScore = parsedServerScore;
      } else {
        finalScore = computedScore;
      }
    } else {
      finalScore = computedScore;
    }

    // Cap at 50 if an anomaly is flagged
    if (anomaly == 1 && finalScore > 50) {
      finalScore = 50;
    }

    // Robust water level parsing:
    // Support all known keys: water_level_percent, water_level, level_pct, tank_level.
    // Clamp to 0.0–100.0% range directly without legacy divisions.
    final rawLevelVal = json['water_level_percent'] ??
        json['water_level'] ??
        json['level_pct'] ??
        json['tank_level'];
    final double rawWaterLevel = double.tryParse(rawLevelVal?.toString() ?? '') ?? waterLevel;
    final double parsedWaterLevel = rawWaterLevel.clamp(0.0, 100.0);

    return SensorReading(
      id: int.tryParse((json['id'] ?? json['reading_id'] ?? 0).toString()) ?? 0,
      timestamp: parseServerTime(json['timestamp'] ?? json['created_at']) ??
          DateTime.now(),
      waterLevelPercent: parsedWaterLevel,
      tdsPpm: tds,
      turbidityNtu: turbidity,
      pumpState: json['pump_state'] == true ||
          json['pump_status'].toString() == '1' ||
          json['pump'].toString() == '1' ||
          json['pump_status'].toString().toUpperCase() == 'ON',
      qualityScore: finalScore,
      temperatureCelsius: double.tryParse(
        (json['temperature'] ??
         json['temp'] ??
         json['water_temp'] ??
         json['temperature_celsius'] ?? '').toString(),
      ),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'timestamp': timestamp.toIso8601String(),
      'water_level_percent': waterLevelPercent,
      'tds_ppm': tdsPpm,
      'turbidity_ntu': turbidityNtu,
      'pump_state': pumpState,
      'quality_score': qualityScore,
      'temperature_celsius': temperatureCelsius,
    };
  }
}
