import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/sensor_reading.dart';
import '../models/quality_assessment.dart';
import '../services/api_service.dart';
import '../services/local_storage.dart';
import '../config/constants.dart';

class DashboardProvider extends ChangeNotifier {
  final ApiService _apiService;
  final LocalStorage _storage;
  Timer? _pollingTimer;

  SensorReading? _current;
  QualityAssessment? _quality;
  bool _loading = false;
  String? _error;
  DateTime? _lastUpdated;
  bool _isOffline = false;

  SensorReading? get current => _current;
  QualityAssessment? get quality => _quality;
  bool get isLoading => _loading;
  String? get error => _error;
  DateTime? get lastUpdated => _lastUpdated;
  bool get isOffline => _isOffline;

  DashboardProvider({
    required ApiService apiService,
    required LocalStorage storage,
  })  : _apiService = apiService,
        _storage = storage {
    _loadCachedData();
  }

  void _loadCachedData() {
    final cached = _storage.getCurrentReading();
    if (cached != null) {
      _current = cached;
      _quality = QualityAssessment.fromSensorData(
        tds: cached.tds,
        turbidity: cached.turbidity,
      );
      _lastUpdated = _storage.getLastFetchTime();
      notifyListeners();
    }
  }

  Future<void> fetchCurrent() async {
    _loading = true;
    _error = null;
    notifyListeners();

    try {
      _current = await _apiService.getCurrentReading();
      _quality = QualityAssessment.fromSensorData(
        tds: _current!.tds,
        turbidity: _current!.turbidity,
      );
      _lastUpdated = DateTime.now();
      _isOffline = false;
      await _storage.saveCurrentReading(_current!);
    } catch (e) {
      _error = e.toString();
      _isOffline = true;
      final cached = _storage.getCurrentReading();
      if (cached != null) {
        _current = cached;
        _quality = QualityAssessment.fromSensorData(
          tds: cached.tds,
          turbidity: cached.turbidity,
        );
      }
    }

    _loading = false;
    notifyListeners();
  }

  void startPolling() {
    _pollingTimer?.cancel();
    _pollingTimer = Timer.periodic(
      const Duration(seconds: AppConstants.pollIntervalSeconds),
      (_) => fetchCurrent(),
    );
  }

  void stopPolling() {
    _pollingTimer?.cancel();
    _pollingTimer = null;
  }

  void refresh() => fetchCurrent();

  @override
  void dispose() {
    stopPolling();
    super.dispose();
  }
}