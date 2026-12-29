// lib/config/api_config.dart
// Single source of truth for all API URLs.
// Supply the backend address and API key at build time with --dart-define.

class ApiConfig {
  static const String baseUrl = String.fromEnvironment('AQUAFLOW_API_BASE_URL', defaultValue: 'https://your-backend.example.com/api');

  /// The backend sends zone-less timestamps in UTC (Render server clock).
  /// Set to false only if the backend switches to local-time timestamps.
  static const bool serverTimestampsAreUtc = true;

  // Device / API Key header for device & API authentication (e.g. /fcm-token, /command)
  static const String deviceKeyHeader     = 'X-Device-Key';
  static const String deviceKey = String.fromEnvironment('AQUAFLOW_API_KEY');

  // Endpoint paths (for reference — used in api_service.dart)
  static const String currentReading      = '/readings/latest';
  static const String historicalReadings  = '/readings/history';
  static const String latestPrediction    = '/predictions';
  static const String pumpCommand         = '/command';
  static const String latestCommand       = '/commands';
  static const String registerFcm         = '/fcm-token';
  static const String alerts              = '/alerts';

  // Authentication endpoints
  static const String authRegister        = '/auth/register';
  static const String authLogin           = '/auth/login';
  static const String authVerify          = '/auth/verify';
  static const String authLogout          = '/auth/logout';
}
