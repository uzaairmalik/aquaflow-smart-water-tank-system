import 'package:flutter/foundation.dart';
import '../models/sensor_reading.dart';
import '../services/api_service.dart';

enum DateRange { week, month, custom }

class HistoryProvider extends ChangeNotifier {
  final ApiService _apiService;

  List<SensorReading> _history = [];
  DateRange _selectedRange = DateRange.week;
  DateTime? _customStart;
  DateTime? _customEnd;
  bool _loading = false;
  String? _error;

  List<SensorReading> get history => _history;
  DateRange get selectedRange => _selectedRange;
  DateTime? get customStart => _customStart;
  DateTime? get customEnd => _customEnd;
  bool get isLoading => _loading;
  String? get error => _error;

  HistoryProvider({required ApiService apiService}) : _apiService = apiService;

  Future<void> fetchHistory() async {
    _loading = true;
    _error = null;
    notifyListeners();

    try {
      int days;
      switch (_selectedRange) {
        case DateRange.week:
          days = 7;
          break;
        case DateRange.month:
          days = 30;
          break;
        case DateRange.custom:
          if (_customStart != null && _customEnd != null) {
            days = _customEnd!.difference(_customStart!).inDays;
          } else {
            days = 7;
          }
          break;
      }
      _history = await _apiService.getHistory(days: days);
    } catch (e) {
      _error = e.toString();
    }

    _loading = false;
    notifyListeners();
  }

  void setDateRange(DateRange range) {
    _selectedRange = range;
    fetchHistory();
  }

  void setCustomRange(DateTime start, DateTime end) {
    _customStart = start;
    _customEnd = end;
    _selectedRange = DateRange.custom;
    fetchHistory();
  }

  List<MapEntry<DateTime, double>> get dailyAverages {
    final Map<DateTime, List<double>> grouped = {};
    for (var reading in _history) {
      final date = DateTime(
        reading.timestamp.year,
        reading.timestamp.month,
        reading.timestamp.day,
      );
      grouped.putIfAbsent(date, () => []).add(reading.waterLevel);
    }
    return grouped.entries.map((e) {
      final avg = e.value.reduce((a, b) => a + b) / e.value.length;
      return MapEntry(e.key, avg);
    }).toList()
      ..sort((a, b) => a.key.compareTo(b.key));
  }

  List<MapEntry<DateTime, double>> get tdsTimeline {
    return _history.map((r) => MapEntry(r.timestamp, r.tds)).toList();
  }

  List<MapEntry<DateTime, double>> get turbidityTimeline {
    return _history.map((r) => MapEntry(r.timestamp, r.turbidity)).toList();
  }
}