// lib/config/app_info.dart
// App identity shown in Settings. Keep [version] and [buildNumber] in sync with
// `version:` in pubspec.yaml — test/ui_helpers_test.dart fails if they drift.

class AppInfo {
  static const String name = 'AquaFlow';
  static const String version = '2.0.3';
  static const int buildNumber = 15;

  static String get displayVersion => '$version (build $buildNumber)';
}
