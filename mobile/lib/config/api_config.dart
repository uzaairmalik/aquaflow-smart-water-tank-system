import 'package:flutter/foundation.dart';

class ApiConfig {
  static const String configuredBaseUrl = String.fromEnvironment(
    'AQUAFLOW_API_BASE_URL',
  );
  static const String apiKey = String.fromEnvironment('AQUAFLOW_API_KEY');

  static String get baseUrl {
    if (configuredBaseUrl.isNotEmpty) {
      return configuredBaseUrl.replaceFirst(RegExp(r'/$'), '');
    }

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return 'https://your-backend.example.com/api/web';
    }

    return 'https://your-backend.example.com/api/web';
  }

  static const Duration timeout = Duration(seconds: 10);
  static const int maxRetries = 3;

  static const String currentEndpoint = '/current';
  static const String historyEndpoint = '/history';
  static const String predictionsEndpoint = '/predictions';
  static const String commandEndpoint = '/command';
  static const String alertsEndpoint = '/alerts';
  static const String fcmTokenEndpoint = '/fcm-token';
}
