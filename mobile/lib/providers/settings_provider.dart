import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/api_config.dart';
import '../services/api_service.dart';
import '../services/notification_service.dart';
import '../services/alert_monitor_service.dart';

enum ConnectionStatus { idle, testing, success, failed }

class SettingsProvider extends ChangeNotifier {
  String _apiUrl = ApiConfig.baseUrl;   // Display only — not used for actual requests
  String? _fcmToken;
  bool _liveBgMonitoring = true;
  ConnectionStatus _connectionStatus = ConnectionStatus.idle;
  String? _connectionDetails;          // Either "Server OK" or error message

  String get apiUrl             => _apiUrl;
  String? get fcmToken          => _fcmToken;
  bool get liveBgMonitoring     => _liveBgMonitoring;
  ConnectionStatus get connectionStatus => _connectionStatus;
  String? get connectionDetails => _connectionDetails;

  SettingsProvider() {
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    _apiUrl = prefs.getString('api_url') ?? ApiConfig.baseUrl;
    _fcmToken = await NotificationService.getStoredToken();
    _liveBgMonitoring = prefs.getBool(AlertMonitorService.liveBgMonitoringKey) ?? true;
    notifyListeners();
  }

  Future<void> setLiveBgMonitoring(bool enabled) async {
    _liveBgMonitoring = enabled;
    notifyListeners();
    await AlertMonitorService.setEnabled(enabled);
  }

  // Test connectivity to the Flask API by calling getCurrentReading()
  Future<void> testConnection() async {
    _connectionStatus = ConnectionStatus.testing;
    _connectionDetails = null;
    notifyListeners();

    try {
      await ApiService.getCurrentReading();
      _connectionStatus = ConnectionStatus.success;
      _connectionDetails = 'Connected ✅ — Server is reachable';
    } catch (e) {
      _connectionStatus = ConnectionStatus.failed;
      // Truncate connection error details safely to avoid overflow in UI
      final errorStr = e.toString();
      _connectionDetails = 'Failed ❌ — ${errorStr.substring(0, errorStr.length.clamp(0, 80))}';
    }
    notifyListeners();
  }
}
