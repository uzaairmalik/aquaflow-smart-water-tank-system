import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/sensor_reading.dart';
import '../services/api_service.dart';
import '../config/app_constants.dart';

// A single daily-aggregated data point for charts
class DailyDataPoint {
  final DateTime date;
  final double avgWaterLevel;
  final double avgTdsPpm;
  final double avgTurbidityNtu;
  final int pumpCycles;     // count of pump state ON→OFF transitions for this day
  final int qualityAlerts;  // count of readings where TDS above 450 ppm OR turbidity above 5 NTU (safety envelope)

  DailyDataPoint({
    required this.date,
    required this.avgWaterLevel,
    required this.avgTdsPpm,
    required this.avgTurbidityNtu,
    required this.pumpCycles,
    required this.qualityAlerts,
  });
}

// Summary statistics over the full period
class HistorySummary {
  final double avgLevel;
  final double avgTds;
  final int totalPumpCycles;
  final int totalQualityAlerts;

  HistorySummary({
    required this.avgLevel,
    required this.avgTds,
    required this.totalPumpCycles,
    required this.totalQualityAlerts,
  });
}

class HistoryProvider extends ChangeNotifier {
  List<DailyDataPoint> _dailyData = [];
  HistorySummary? _summary;
  bool _isLoading = false;
  String? _errorMessage;
  int _selectedDays = 7;   // 7 or 30
  int? _liveDataDays;      // period of the currently shown LIVE data, if any

  List<DailyDataPoint> get dailyData  => _dailyData;
  HistorySummary? get summary         => _summary;
  bool get isLoading                  => _isLoading;
  String? get errorMessage            => _errorMessage;
  int get selectedDays                => _selectedDays;

  // Called when screen opens and when toggle changes
  Future<void> fetchHistory({int days = 7}) async {
    debugPrint('HistoryProvider: fetchHistory starting. days = $days');
    _selectedDays = days;
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      debugPrint('HistoryProvider: calling ApiService.getHistoricalReadings');
      final readings = await ApiService.getHistoricalReadings(days);
      // Sort chronologically ascending to ensure reliable transition and aggregation logic
      readings.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      debugPrint('HistoryProvider: ApiService returned ${readings.length} readings');
      _processReadings(readings);
      _liveDataDays = days;
    } catch (e) {
      if (_liveDataDays == days && _dailyData.isNotEmpty) {
        // A refresh of the same period failed: keep the live data already on
        // screen instead of replacing it with simulated history (matches the
        // Dashboard and Quality providers).
        debugPrint('HistoryProvider: refresh failed ($e). Keeping last live data.');
        _errorMessage = 'Could not refresh. Showing the last loaded history.';
      } else {
        debugPrint('HistoryProvider: ApiService threw exception: $e. Using simulated fallback data.');
        _errorMessage = '[Offline Mode] Server unreachable. Showing simulated history.';

        // Fallback: no live data for this period yet -> simulated history.
        final mockReadings = _generateMockReadings(days);
        _processReadings(mockReadings);
        _liveDataDays = null;
      }
    } finally {
      _isLoading = false;
      debugPrint('HistoryProvider: fetchHistory completed. isLoading = $_isLoading, dailyData count = ${_dailyData.length}, errorMessage = $_errorMessage');
      notifyListeners();
    }
  }

  // Groups readings by calendar day, computes daily averages and metrics.
  // Architecture Section 11.5 specifies this aggregation logic.
  void _processReadings(List<SensorReading> readings) {
    if (readings.isEmpty) {
      _dailyData = [];
      _summary = null;
      return;
    }

    // Group by date string "yyyy-MM-dd"
    final Map<String, List<SensorReading>> groupedByDay = {};
    for (final r in readings) {
      final dayKey = DateFormat('yyyy-MM-dd').format(r.timestamp);
      groupedByDay.putIfAbsent(dayKey, () => []).add(r);
    }

    final sortedDays = groupedByDay.keys.toList()..sort();
    _dailyData = sortedDays.map((dayKey) {
      final dayReadings = groupedByDay[dayKey]!;

      // Compute daily averages
      final avgLevel = dayReadings.map((r) => r.waterLevelPercent)
          .reduce((a, b) => a + b) / dayReadings.length;
      final avgTds = dayReadings.map((r) => r.tdsPpm)
          .reduce((a, b) => a + b) / dayReadings.length;
      final avgTurbidity = dayReadings.map((r) => r.turbidityNtu)
          .reduce((a, b) => a + b) / dayReadings.length;

      // Count pump state ON→OFF transitions (pump cycles) for this day
      int pumpCycles = 0;
      for (int i = 1; i < dayReadings.length; i++) {
        if (dayReadings[i - 1].pumpState == true &&
            dayReadings[i].pumpState == false) {
          pumpCycles++;
        }
      }

      // Count quality alerts (readings where water is unsafe)
      final qualityAlerts = dayReadings.where((r) =>
        r.tdsPpm > AquaFlowConstants.tdsAlertThreshold ||
        r.turbidityNtu > AquaFlowConstants.turbidityAlert
      ).length;

      return DailyDataPoint(
        date: DateTime.parse(dayKey),
        avgWaterLevel: avgLevel,
        avgTdsPpm: avgTds,
        avgTurbidityNtu: avgTurbidity,
        pumpCycles: pumpCycles,
        qualityAlerts: qualityAlerts,
      );
    }).toList();

    // Build period summary
    if (_dailyData.isNotEmpty) {
      _summary = HistorySummary(
        avgLevel: _dailyData.map((d) => d.avgWaterLevel)
            .reduce((a, b) => a + b) / _dailyData.length,
        avgTds: _dailyData.map((d) => d.avgTdsPpm)
            .reduce((a, b) => a + b) / _dailyData.length,
        totalPumpCycles: _dailyData.fold(0, (sum, d) => sum + d.pumpCycles),
        totalQualityAlerts: _dailyData.fold(0, (sum, d) => sum + d.qualityAlerts),
      );
    }
  }

  // Generates simulated historical readings
  List<SensorReading> _generateMockReadings(int days) {
    final List<SensorReading> readings = [];
    final now = DateTime.now();
    
    // Align starting date to days-1 ago at the start of that day
    final startDate = DateTime(now.year, now.month, now.day).subtract(Duration(days: days - 1));
    
    int idCounter = 0;
    for (int d = 0; d < days; d++) {
      final currentDay = startDate.add(Duration(days: d));
      for (int h = 0; h < 24; h++) {
        final timestamp = DateTime(currentDay.year, currentDay.month, currentDay.day, h);
        
        // Simulated water level daily cycle (hourly)
        final cyclePosition = h % 12;
        double level;
        bool pumpState;
        
        if (cyclePosition < 8) {
          level = 85.0 - (cyclePosition / 8.0) * 65.0; // 85 to 20
          pumpState = false;
        } else if (cyclePosition < 10) {
          level = 20.0 + ((cyclePosition - 8.0) / 2.0) * 65.0; // 20 to 85 (auto-off)
          pumpState = true;
        } else {
          level = 85.0 - ((cyclePosition - 10.0) / 2.0) * 5.0; // 85 to 80
          pumpState = false;
        }
        
        // TDS values: normal range is 230 to 260 ppm.
        double tdsBase = 245.0;
        // Introduce quality alert spikes on certain days
        if (days == 7 && d == 3) {
          tdsBase = 530.0;
        } else if (days == 30 && (d == 5 || d == 12 || d == 20)) {
          tdsBase = 530.0;
        }
        
        // Add slight variation
        final double tdsOffset = 15.0 * (h % 2 == 0 ? 0.5 : -0.5) * (d % 3 == 0 ? 1.2 : 0.8);
        final tds = tdsBase + tdsOffset;
        
        // Turbidity values: normal range is 1.5 to 2.5 NTU.
        double turbBase = 2.1;
        if (days == 7 && d == 4) {
          turbBase = 11.5;
        } else if (days == 30 && (d == 8 || d == 18 || d == 25)) {
          turbBase = 11.5;
        }
        
        final double turbOffset = 0.5 * (h % 2 == 0 ? -0.4 : 0.4);
        final turbidity = turbBase + turbOffset;
        
        readings.add(SensorReading(
          id: idCounter++,
          timestamp: timestamp,
          waterLevelPercent: level,
          tdsPpm: tds,
          turbidityNtu: turbidity,
          pumpState: pumpState,
          qualityScore: 86,
        ));
      }
    }
    
    return readings;
  }
}
