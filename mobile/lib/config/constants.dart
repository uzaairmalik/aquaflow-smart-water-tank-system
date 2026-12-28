class AppConstants {
  static const int pollIntervalSeconds = 5;
  static const int predictionRefreshMinutes = 30;
  static const int manualOverrideMinutes = 30;
  static const int cacheDurationMinutes = 5;

  // Thresholds
  static const double waterLevelLow = 20.0;
  static const double waterLevelHigh = 95.0;
  static const double waterLevelCritical = 15.0;
  static const double tdsSafeLimit = 500.0;
  static const double tdsWarningLimit = 300.0;
  static const double turbidityLimit = 10.0;
  static const double tdsEmergencyLimit = 800.0;

  // Usage rates
  static const double avgUsageRatePercentPerHour = 2.1;

  static const String appName = 'AquaFlow';
  static const String appTagline = 'Smart Water Management';
}