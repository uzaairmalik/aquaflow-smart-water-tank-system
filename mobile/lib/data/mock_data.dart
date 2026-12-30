// lib/data/mock_data.dart
// Complete set of mock data objects for offline development and FYP demo.
// Explicitly tagged as [MOCK] to follow industry best practices for offline state handling.

import '../models/sensor_reading.dart';
import '../models/ml_prediction.dart';

class MockData {

  // ── Mock Current Reading (for DashboardProvider) ──────────────────────────
  // Represents a moderately-filled tank with normal-safe water quality.
  // Pump is off (tank is being used, not being filled).
  static SensorReading get currentReading => SensorReading(
    id: 1001,
    timestamp: DateTime.now().subtract(const Duration(seconds: 8)),
    waterLevelPercent: 68.5,
    tdsPpm: 245.0,       // Safe range (<300)
    turbidityNtu: 2.8,   // Clear water (<5)
    pumpState: false,
    qualityScore: 87,
    temperatureCelsius: 28.4, // Normal range
  );

  // ── Mock Critical Reading (for testing alert states) ─────────────────────
  // Use this to test: red gauge, danger badges, low-level warnings
  static SensorReading get criticalReading => SensorReading(
    id: 1002,
    timestamp: DateTime.now().subtract(const Duration(seconds: 5)),
    waterLevelPercent: 12.0,
    tdsPpm: 540.0,       // Critical! (>500)
    turbidityNtu: 12.5,  // Critical! (>10)
    pumpState: true,     // Pump running to refill
    qualityScore: 31,
    temperatureCelsius: 46.2, // Hot range
  );

  // ── Mock 24-Hour History (for Water Quality and History screens) ──────────
  // Generates 24 hourly readings simulating realistic daily usage pattern
  static List<SensorReading> get history24h {
    final now = DateTime.now();
    return List.generate(24, (i) {
      // Water level starts at 90%, drops 2.5% per hour
      final level = (90.0 - (i * 2.5)).clamp(15.0, 100.0);
      // TDS slightly varies around 250 ppm
      final tds = 230.0 + (i % 6) * 12.0;
      // Turbidity varies naturally
      final turbidity = 1.5 + (i % 4) * 0.8;

      return SensorReading(
        id: 2000 + i,
        timestamp: now.subtract(Duration(hours: 23 - i)),
        waterLevelPercent: level,
        tdsPpm: tds,
        turbidityNtu: turbidity,
        pumpState: level < 25.0,   // Pump ON when level is low
        qualityScore: 90 - (i % 8),
        temperatureCelsius: 20.0 + (i % 8) * 1.5,
      );
    });
  }

  // ── Mock 7-Day History ────────────────────────────────────────────────────
  // One reading per hour for 7 days (aggregate daily data for History screen)
  static List<SensorReading> get history7d {
    final now = DateTime.now();
    return List.generate(7 * 24, (i) {
      final level = (85.0 - (i % 24) * 2.0).clamp(20.0, 100.0);
      return SensorReading(
        id: 3000 + i,
        timestamp: now.subtract(Duration(hours: (7 * 24) - i)),
        waterLevelPercent: level,
        tdsPpm: 220.0 + (i % 12) * 15.0,
        turbidityNtu: 2.0 + (i % 5) * 0.7,
        pumpState: level < 25.0,
        qualityScore: 82 + (i % 10) - 5,
        temperatureCelsius: 24.0 + (i % 12) * 1.0,
      );
    });
  }

  // ── Mock ML Prediction (for Predictions screen) ───────────────────────────
  // Offline/simulated only, mirroring the live contract: 1-step damped
  // persistence next-step level, no depletion countdown, no usage-rate or
  // pump-time estimate, and no 24 h quality forecast. Nulls are deliberate
  // so a demo can never show fabricated numbers the backend would not send.
  static MLPrediction get prediction => MLPrediction(
    id: 5001,
    generatedAt: DateTime.now().subtract(const Duration(minutes: 18)),
    hoursUntilEmpty: null,
    minutesUntilEmpty: null,
    pumpOnRecommendationTime: null,
    estimatedFillDurationMinutes: 45,
    usageRatePercentPerHour: null,
    qualityForecast24h: const [],
    // Simulated next-step level (%) near MockData.currentReading (68.5%).
    nextStepLevel: 68.2,
    anomalyDetected: false,
    anomalyDescription: null,
    usagePatternNote: '[MOCK] Offline simulated next-step forecast; '
        'no depletion estimate available',
    modelUsed: '[MOCK] Damped Persistence (k=0.70) - offline simulated',
    modelMae: null,
    qualityTrend: 'STABLE',
  );

  // ── Mock Prediction with Anomaly (for testing anomaly detection UI) ───────
  static MLPrediction get predictionWithAnomaly => MLPrediction(
    id: 5002,
    generatedAt: DateTime.now().subtract(const Duration(minutes: 5)),
    hoursUntilEmpty: null,
    minutesUntilEmpty: null,
    pumpOnRecommendationTime: null,
    estimatedFillDurationMinutes: 35,
    usageRatePercentPerHour: null,
    qualityForecast24h: const [],
    // Simulated next-step level (%) near MockData.criticalReading (12.0%).
    nextStepLevel: 11.8,
    anomalyDetected: true,
    anomalyDescription: '[MOCK WARNING] Simulated anomaly flag for UI '
        'testing only. No live Isolation Forest score in offline mock.',
    usagePatternNote: '[MOCK] Simulated anomaly - offline demo only',
    modelUsed: '[MOCK] Damped Persistence (k=0.70) - offline simulated',
    modelMae: null,
    qualityTrend: 'DEGRADING',
  );
}
