import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/alert.dart';
import '../services/api_service.dart';

class AlertsProvider extends ChangeNotifier {
  final ApiService _apiService;
  Timer? _pollingTimer;

  List<Alert> _alerts = [];
  bool _loading = false;
  String? _error;
  DateTime? _lastUpdated;

  List<Alert> get alerts => _alerts;
  bool get isLoading => _loading;
  String? get error => _error;
  DateTime? get lastUpdated => _lastUpdated;

  int get unreadCount => _alerts.where((a) => !a.read).length;

  AlertsProvider({required ApiService apiService}) : _apiService = apiService;

  Future<void> fetchAlerts({bool silent = false}) async {
    if (!silent) {
      _loading = true;
      _error = null;
      notifyListeners();
    }

    try {
      final fetched = await _apiService.getAlerts();
      // Sort: critical first, then newer timestamps first
      fetched.sort((a, b) {
        if (a.priority != b.priority) {
          return a.priority == AlertPriority.critical ? -1 : 1;
        }
        return b.timestamp.compareTo(a.timestamp);
      });
      _alerts = fetched;
      _lastUpdated = DateTime.now();
      _error = null;
    } catch (e) {
      _error = e.toString();
    }

    _loading = false;
    notifyListeners();
  }

  Future<void> markAsRead(String id) async {
    // Optimistic UI update
    final index = _alerts.indexWhere((a) => a.id == id);
    if (index == -1 || _alerts[index].read) return;

    final originalAlert = _alerts[index];
    _alerts[index] = originalAlert.copyWith(read: true);
    notifyListeners();

    try {
      final success = await _apiService.markAlertRead(id);
      if (!success) {
        // Rollback on failure
        _alerts[index] = originalAlert;
        notifyListeners();
      }
    } catch (_) {
      // Rollback on network error
      _alerts[index] = originalAlert;
      notifyListeners();
    }
  }

  Future<void> markAllAsRead() async {
    final unreadAlerts = _alerts.where((a) => !a.read).toList();
    if (unreadAlerts.isEmpty) return;

    // Optimistically mark all as read
    final originalAlerts = List<Alert>.from(_alerts);
    for (var i = 0; i < _alerts.length; i++) {
      if (!_alerts[i].read) {
        _alerts[i] = _alerts[i].copyWith(read: true);
      }
    }
    notifyListeners();

    try {
      // Trigger all API requests in parallel
      final futures = unreadAlerts.map((a) => _apiService.markAlertRead(a.id));
      await Future.wait(futures);
    } catch (_) {
      // On failure, fetch fresh data to ensure correct state
      _alerts = originalAlerts;
      notifyListeners();
    }
  }

  void startPolling({int intervalSeconds = 15}) {
    _pollingTimer?.cancel();
    _pollingTimer = Timer.periodic(
      Duration(seconds: intervalSeconds),
      (_) => fetchAlerts(silent: true),
    );
  }

  void stopPolling() {
    _pollingTimer?.cancel();
    _pollingTimer = null;
  }

  @override
  void dispose() {
    stopPolling();
    super.dispose();
  }
}
