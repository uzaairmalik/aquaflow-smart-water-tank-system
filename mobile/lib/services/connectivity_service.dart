import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';

typedef ConnectivityCallback = void Function(bool isOnline);

class ConnectivityService {
  final Connectivity _connectivity = Connectivity();
  StreamSubscription<ConnectivityResult>? _subscription;
  ConnectivityCallback? _callback;
  bool _isOnline = true;

  bool get isOnline => _isOnline;

  void initialize({ConnectivityCallback? onChanged}) {
    _callback = onChanged;
    _checkConnectivity();
    _subscription = _connectivity.onConnectivityChanged.listen(_handleConnectivity);
  }

  Future<void> _checkConnectivity() async {
    final result = await _connectivity.checkConnectivity();
    _handleConnectivity(result);
  }

  void _handleConnectivity(ConnectivityResult result) {
    final wasOnline = _isOnline;
    _isOnline = result != ConnectivityResult.none;

    if (_isOnline != wasOnline && _callback != null) {
      _callback!(_isOnline);
    }
  }

  Future<bool> checkConnection() async {
    final result = await _connectivity.checkConnectivity();
    _isOnline = result != ConnectivityResult.none;
    return _isOnline;
  }

  void dispose() {
    _subscription?.cancel();
  }
}