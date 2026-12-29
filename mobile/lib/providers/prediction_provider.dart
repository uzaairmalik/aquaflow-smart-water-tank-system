import 'package:flutter/material.dart';
import '../models/ml_prediction.dart';
import '../services/api_service.dart';
import '../data/mock_data.dart';

class PredictionProvider extends ChangeNotifier {
  MLPrediction? _prediction;
  bool _isLoading = false;
  String? _errorMessage;

  MLPrediction? get prediction  => _prediction;
  bool get isLoading            => _isLoading;
  String? get errorMessage      => _errorMessage;

  Future<void> fetchPrediction() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final pred = await ApiService.getLatestPrediction();
      _prediction = pred;
    } catch (e) {
      _errorMessage = '[Offline Mode] Server unreachable. Showing simulated predictions.';
      
      // Fallback: If no successful prediction has been loaded yet,
      // load mock prediction data matching the layout mockup exactly.
      _prediction ??= MockData.prediction;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }
}
