import 'dart:async';
import 'package:flutter/material.dart';
import '../models/sensor_reading.dart';
import '../services/api_service.dart';
import '../services/alert_processor.dart';
import '../config/app_constants.dart';
import '../data/mock_data.dart';

class DashboardProvider extends ChangeNotifier {
  SensorReading? _currentReading;
  bool _isLoading = false;
  String? _errorMessage;
  Timer? _refreshTimer;
  DateTime? _lastUpdated;
  bool _isFetching = false;
  int _consecutiveFailures = 0;
  bool _isShowingSimulatedData = false;

  SensorReading? get currentReading => _currentReading;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  DateTime? get lastUpdated => _lastUpdated;

  /// True while [currentReading] is the offline MockData fallback rather than
  /// live telemetry. The relay (ControlProvider) must never treat it as a real
  /// ESP32 reading, otherwise a simulated "fresh" timestamp would show the
  /// device as ONLINE and enable Turn ON while the server is unreachable.
  bool get isShowingSimulatedData => _isShowingSimulatedData;

  // Call from DashboardScreen.initState()
  void startAutoRefresh() {
    if (_refreshTimer != null) return; // Prevent multiple timers
    fetchCurrentReading();   // Immediate first fetch
    _refreshTimer = Timer.periodic(
      const Duration(seconds: AquaFlowConstants.dashboardRefreshSec),
      (_) => fetchCurrentReading(),
    );
  }

  // Call from DashboardScreen.dispose()
  void stopAutoRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
  }

  // Called when app returns from background / recent apps
  void onAppResume() {
    _consecutiveFailures = 0;
    _errorMessage = null;
    fetchCurrentReading();
    _checkAlertsOnResume();
  }

  Future<void> _checkAlertsOnResume() async {
    try {
      final alerts = await ApiService.getAlerts();
      await AlertProcessor.processAlerts(alerts, isForegroundUi: true);
    } catch (e) {
      debugPrint('DashboardProvider alert check on resume error: $e');
    }
  }

  Future<void> fetchCurrentReading() async {
    if (_isFetching) return; // Prevent duplicate overlapping fetches
    _isFetching = true;

    if (_currentReading == null) {
      _isLoading = true;
      notifyListeners();
    }
    try {
      final reading = await ApiService.getCurrentReading();
      _currentReading = reading;
      _isShowingSimulatedData = false;
      _lastUpdated = DateTime.now();
      _errorMessage = null;
      _consecutiveFailures = 0;
    } catch (e) {
      _consecutiveFailures++;
      debugPrint('DashboardProvider fetch error (failure $_consecutiveFailures): $e');

      if (_currentReading == null) {
        // Only if first load fails repeatedly do we fall back to mock data
        if (_consecutiveFailures >= 2) {
          _currentReading = MockData.currentReading;
          _isShowingSimulatedData = true;
          _lastUpdated = DateTime.now();
          _errorMessage = '[Offline Mode] Server unreachable. Showing simulated dashboard data.';
        }
      } else {
        // When live data is already present, NEVER replace it with simulated data!
        // Only show a soft reconnecting banner if connection is persistently down (>4 consecutive fails)
        if (_consecutiveFailures >= 5) {
          _errorMessage = 'Reconnecting to sensor stream...';
        }
      }
    } finally {
      _isFetching = false;
      _isLoading = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }
}
