import 'dart:async';
import 'package:flutter/material.dart';
import '../models/sensor_reading.dart';
import '../services/api_service.dart';
import '../config/app_constants.dart';
import '../data/mock_data.dart';

// A bucketed data point for chart display
class ChartDataPoint {
  final DateTime time;
  final double value;
  ChartDataPoint(this.time, this.value);
}

class QualityProvider extends ChangeNotifier {
  List<SensorReading> _rawReadings = [];
  List<ChartDataPoint> _tdsChartData = [];
  List<ChartDataPoint> _turbidityChartData = [];
  SensorReading? _latestReading;
  bool _isLoading = false;
  String? _errorMessage;
  Timer? _refreshTimer;
  bool _isFetching = false;

  List<ChartDataPoint> get tdsChartData       => _tdsChartData;
  List<ChartDataPoint> get turbidityChartData => _turbidityChartData;
  SensorReading? get latestReading            => _latestReading;
  bool get isLoading                          => _isLoading;
  String? get errorMessage                    => _errorMessage;

  void startAutoRefresh() {
    if (_refreshTimer != null) return; // Prevent duplicate timers
    fetchQualityData();
    _refreshTimer = Timer.periodic(
      const Duration(seconds: AquaFlowConstants.qualityRefreshSec),
      (_) => fetchQualityData(),
    );
  }

  void stopAutoRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
  }

  Future<void> fetchQualityData() async {
    if (_isFetching) return; // Prevent overlapping requests
    _isFetching = true;

    if (_rawReadings.isEmpty) {
      _isLoading = true;
      notifyListeners();
    }
    try {
      _errorMessage = null;

      // 1. Fetch history for the charts (24h)
      List<SensorReading> readings = await ApiService.getHistoricalReadings(1);
      if (readings.isEmpty) {
        readings = await ApiService.getHistoricalReadings(7);
      }

      // Sort chronologically ascending so that readings.last is guaranteed to be the most recent
      readings.sort((a, b) => a.timestamp.compareTo(b.timestamp));

      if (readings.isEmpty) {
        // Fallback: If history empty, try to get at least current reading
        try {
          final current = await ApiService.getCurrentReading();
          _latestReading = current;
        } catch (_) {}

        if (_latestReading == null) {
          _errorMessage = 'No recent readings found in database. Showing simulated quality charts.';
          final mockReadings = MockData.history24h;
          _rawReadings = mockReadings;
          _latestReading = mockReadings.last;
          _aggregateToChartData(mockReadings);
        }
      } else {
        _rawReadings = readings;
        _latestReading = readings.last;
        _aggregateToChartData(readings);
      }
    } catch (e) {
      debugPrint('QualityProvider: fetchQualityData error: $e');
      // If we already have readings, keep them without flashing simulated data
      if (_rawReadings.isEmpty) {
        _errorMessage = '[Offline Mode] Server unreachable. Showing simulated quality charts.';
        final mockReadings = MockData.history24h;
        _rawReadings = mockReadings;
        _latestReading ??= mockReadings.last;
        _aggregateToChartData(mockReadings);
      }
    } finally {
      _isFetching = false;
      _isLoading = false;
      notifyListeners();
    }
  }

  // Groups raw readings into 15-minute buckets and computes average.
  // Raw data comes every 5 seconds — far too many points for a chart.
  void _aggregateToChartData(List<SensorReading> readings) {
    if (readings.isEmpty) return;

    // Group by 15-minute bucket
    final Map<String, List<SensorReading>> buckets = {};
    for (final r in readings) {
      // Round down to nearest 15 minutes
      final bucket = DateTime(
        r.timestamp.year, r.timestamp.month, r.timestamp.day,
        r.timestamp.hour, (r.timestamp.minute ~/ 15) * 15,
      );
      final key = bucket.toIso8601String();
      buckets.putIfAbsent(key, () => []).add(r);
    }

    // Compute averages per bucket
    final sorted = buckets.keys.toList()..sort();
    _tdsChartData = sorted.map((key) {
      final bucket = buckets[key]!;
      final avgTds = bucket.map((r) => r.tdsPpm).reduce((a, b) => a + b) / bucket.length;
      return ChartDataPoint(DateTime.parse(key), avgTds);
    }).toList();

    _turbidityChartData = sorted.map((key) {
      final bucket = buckets[key]!;
      final avgTurb = bucket.map((r) => r.turbidityNtu).reduce((a, b) => a + b) / bucket.length;
      return ChartDataPoint(DateTime.parse(key), avgTurb);
    }).toList();
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }
}
