import 'package:flutter/foundation.dart';
import '../models/sensor_reading.dart';
import '../models/quality_assessment.dart';
import '../services/api_service.dart';

class QualityProvider extends ChangeNotifier {
  final ApiService _apiService;

  List<SensorReading> _history = [];
  bool _loading = false;
  String? _error;
  QualityAssessment? _currentQuality;

  List<SensorReading> get history => _history;
  bool get isLoading => _loading;
  String? get error => _error;
  QualityAssessment? get currentQuality => _currentQuality;

  QualityProvider({required ApiService apiService}) : _apiService = apiService;

  Future<void> fetchHistory({int days = 1}) async {
    _loading = true;
    _error = null;
    notifyListeners();

    try {
      _history = await _apiService.getHistory(days: days);
      if (_history.isNotEmpty) {
        final latest = _history.last;
        _currentQuality = QualityAssessment.fromSensorData(
          tds: latest.tds,
          turbidity: latest.turbidity,
        );
      }
    } catch (e) {
      _error = e.toString();
    }

    _loading = false;
    notifyListeners();
  }

  void updateCurrentTds(double tds, double turbidity) {
    _currentQuality = QualityAssessment.fromSensorData(
      tds: tds,
      turbidity: turbidity,
    );
    notifyListeners();
  }

  double get averageTds {
    if (_history.isEmpty) return 0;
    return _history.map((r) => r.tds).reduce((a, b) => a + b) / _history.length;
  }

  double get averageTurbidity {
    if (_history.isEmpty) return 0;
    return _history.map((r) => r.turbidity).reduce((a, b) => a + b) / _history.length;
  }
}