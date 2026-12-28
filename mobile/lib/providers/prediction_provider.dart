import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/prediction.dart';
import '../services/api_service.dart';
import '../services/local_storage.dart';
import '../config/constants.dart';

class PredictionProvider extends ChangeNotifier {
  final ApiService _apiService;
  final LocalStorage _storage;
  Timer? _refreshTimer;

  Prediction? _prediction;
  bool _loading = false;
  String? _error;
  // DateTime? _lastFetch;

  Prediction? get prediction => _prediction;
  bool get isLoading => _loading;
  String? get error => _error;

  PredictionProvider({
    required ApiService apiService,
    required LocalStorage storage,
  })  : _apiService = apiService,
        _storage = storage {
    _loadCached();
  }

  void _loadCached() {
    final cached = _storage.getPredictions();
    if (cached != null) {
      _prediction = cached;
      notifyListeners();
    }
  }

  Future<void> fetchPredictions() async {
    _loading = true;
    _error = null;
    notifyListeners();

    try {
      _prediction = await _apiService.getPredictions();
      //_lastFetch = DateTime.now();
      await _storage.savePredictions(_prediction!);
    } catch (e) {
      _error = e.toString();
      final cached = _storage.getPredictions();
      if (cached != null) {
        _prediction = cached;
      }
    }

    _loading = false;
    notifyListeners();
  }

  void startAutoRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(
      const Duration(minutes: AppConstants.predictionRefreshMinutes),
      (_) => fetchPredictions(),
    );
  }

  void stopAutoRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
  }

  Duration get timeUntilEmpty {
    if (_prediction == null) return Duration.zero;
    final hours = _prediction!.hoursUntilEmpty;
    return Duration(minutes: (hours * 60).round());
  }

  @override
  void dispose() {
    stopAutoRefresh();
    super.dispose();
  }
}
