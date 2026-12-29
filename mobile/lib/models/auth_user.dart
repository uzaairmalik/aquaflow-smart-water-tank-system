// lib/models/auth_user.dart

class AuthUser {
  final String email;       // Primary identifier — always present
  final String username;    // Secondary identifier — always present after registration
  final String role;        // "user" or "admin"
  final String? token;      // null/empty for offline admin session only

  const AuthUser({
    required this.email,
    required this.username,
    required this.role,
    this.token,
  });

  bool get isAdmin => role == 'admin';
  bool get hasServerToken => token != null && token!.isNotEmpty;

  factory AuthUser.fromJson(Map<String, dynamic> json, String rawToken) {
    return AuthUser(
      email:    json['email']?.toString()    ?? '',
      username: json['username']?.toString() ?? '',
      role:     json['role']?.toString()     ?? 'user',
      token:    rawToken,
    );
  }

  // Rebuild from SharedPreferences on app restart
  factory AuthUser.fromPrefs({
    required String email,
    required String username,
    required String role,
    required String token,
  }) {
    return AuthUser(
      email: email,
      username: username,
      role: role,
      token: token.isEmpty ? null : token,
    );
  }
}
