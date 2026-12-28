import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/sensor_reading.dart';
import '../models/prediction.dart';

class LocalStorage {
  static const String _currentReadingKey = 'current_reading';
  static const String _predictionsKey = 'predictions';
  static const String _lastFetchKey = 'last_fetch';
  static const String _offlineReadingsKey = 'offline_readings';

  final SharedPreferences _prefs;

  LocalStorage(this._prefs);

  static Future<LocalStorage> init() async {
    final prefs = await SharedPreferences.getInstance();
    return LocalStorage(prefs);
  }

  Future<void> saveCurrentReading(SensorReading reading) async {
    await _prefs.setString(_currentReadingKey, jsonEncode(reading.toJson()));
    await _prefs.setInt(_lastFetchKey, DateTime.now().millisecondsSinceEpoch);
  }

  SensorReading? getCurrentReading() {
    final data = _prefs.getString(_currentReadingKey);
    if (data != null) {
      return SensorReading.fromJson(jsonDecode(data));
    }
    return null;
  }

  Future<void> savePredictions(Prediction predictions) async {
    await _prefs.setString(_predictionsKey, jsonEncode({
      'hours_until_empty': predictions.hoursUntilEmpty,
      'usage_rate': predictions.usageRatePercentPerHour,
      'recommended_pump_time': predictions.recommendedPumpOnTime,
      'fill_minutes': predictions.estimatedFillMinutes,
      'anomaly_detected': predictions.anomalyDetected,
      'anomaly_reason': predictions.anomalyReason,
      'model_version': predictions.modelVersion,
      'model_accuracy': predictions.modelAccuracy,
      'last_trained': predictions.lastTrained.toIso8601String(),
    }));
  }

  Prediction? getPredictions() {
    final data = _prefs.getString(_predictionsKey);
    if (data != null) {
      return Prediction.fromJson(jsonDecode(data));
    }
    return null;
  }

  bool isCacheValid({int maxAgeMinutes = 5}) {
    final lastFetch = _prefs.getInt(_lastFetchKey);
    if (lastFetch == null) return false;
    final age = DateTime.now().millisecondsSinceEpoch - lastFetch;
    return age < (maxAgeMinutes * 60 * 1000);
  }

  DateTime? getLastFetchTime() {
    final timestamp = _prefs.getInt(_lastFetchKey);
    if (timestamp != null) {
      return DateTime.fromMillisecondsSinceEpoch(timestamp);
    }
    return null;
  }

  Future<void> clearAll() async {
    await _prefs.clear();
  }
}