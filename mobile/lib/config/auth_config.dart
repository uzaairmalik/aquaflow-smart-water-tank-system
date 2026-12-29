// lib/config/auth_config.dart
// Authentication settings (Firebase Authentication + Firestore user profiles).
// See docs/FIREBASE_AUTH_SETUP.md for the one-time Firebase console setup.

class AuthConfig {
  /// The administrator account. Create this user once in the Firebase console
  /// (Authentication -> Users -> Add user) BEFORE sharing the app, so nobody
  /// else can register this address. Signing in as "admin" maps to it.
  static const String adminEmail = String.fromEnvironment('AQUAFLOW_ADMIN_EMAIL', defaultValue: 'admin@example.com');
  static const String adminUsername = 'admin';

  /// Built-in offline admin (kept as requested so the demo admin always works,
  /// even before Firebase is configured or without internet).
  /// SECURITY: these credentials ship inside the APK. Set to false for a
  /// production release once the Firebase admin account exists.
  static const bool allowOfflineAdmin = false;
  static const String offlineAdminPassword = '';

  /// Firestore collections.
  static const String usersCollection = 'users';
  static const String usernamesCollection = 'usernames';

  /// Usernames: 3-30 chars of lowercase letters, digits, "_" or ".".
  /// Must match the rule in firebase/firestore.rules.
  static final RegExp usernamePattern = RegExp(r'^[a-z0-9_.]{3,30}$');

  /// Firebase Authentication's own minimum.
  static const int minPasswordLength = 6;
}
