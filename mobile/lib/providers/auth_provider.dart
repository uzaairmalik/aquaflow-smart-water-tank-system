// lib/providers/auth_provider.dart
// Authentication state. Accounts live in Firebase Authentication with a
// Firestore profile (role); see services/auth_service.dart.

import 'package:flutter/material.dart';
import '../models/auth_user.dart';
import '../services/auth_service.dart';
import '../services/alert_monitor_service.dart';

enum AuthStatus { unknown, authenticated, unauthenticated }

class AuthProvider extends ChangeNotifier {
  final AuthBackend _backend;

  AuthUser? _user;
  AuthStatus _status = AuthStatus.unknown;
  String? _errorMessage;
  bool _isLoading = false;

  AuthProvider({AuthBackend? backend}) : _backend = backend ?? FirebaseAuthService();

  // Getters
  AuthUser? get user => _user;
  AuthStatus get status => _status;
  String? get errorMessage => _errorMessage;
  bool get isLoading => _isLoading;
  bool get isAuthenticated => _status == AuthStatus.authenticated;

  /// True for the built-in offline admin (no Firebase session).
  bool get isOfflineSession =>
      _user != null && AuthSessionCache.isOfflineAdminSession(_user!);

  // Restore an existing session on app start (Firebase keeps users signed in).
  Future<void> checkStoredSession() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final cached = await AuthSessionCache.load();
      AuthUser? restored;
      try {
        restored = await _backend.restoreSession();
      } catch (e) {
        debugPrint('AuthProvider: Firebase restore failed: $e');
      }

      if (restored != null) {
        _user = restored;
        _status = AuthStatus.authenticated;
      } else if (cached != null && AuthSessionCache.isOfflineAdminSession(cached)) {
        _user = cached;
        _status = AuthStatus.authenticated;
      } else {
        // Stale cache from an older build/session: start clean.
        if (cached != null) await AuthSessionCache.clear();
        _user = null;
        _status = AuthStatus.unauthenticated;
      }
      if (_status == AuthStatus.authenticated) {
        AlertMonitorService.startMonitoring();
      }
    } catch (_) {
      _user = null;
      _status = AuthStatus.unauthenticated;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // Login with email OR username + password.
  Future<void> login(String identifier, String password) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _user = await _backend.signIn(identifier, password);
      _status = AuthStatus.authenticated;
      AlertMonitorService.startMonitoring();
    } catch (e) {
      final error = AuthException.from(e);

      // Built-in admin keeps working without internet or before the Firebase
      // admin account exists (see AuthConfig.allowOfflineAdmin).
      final offlineAdmin = AuthSessionCache.tryOfflineAdmin(identifier, password);
      if (offlineAdmin != null) {
        await AuthSessionCache.save(offlineAdmin);
        _user = offlineAdmin;
        _status = AuthStatus.authenticated;
        AlertMonitorService.startMonitoring();
      } else {
        _errorMessage = error.message;
        _status = AuthStatus.unauthenticated;
      }
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // Create a new account (always a normal 'user' unless it is the admin email).
  Future<void> register(String email, String username, String password) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _user = await _backend.register(email, username, password);
      _status = AuthStatus.authenticated;
      AlertMonitorService.startMonitoring();
    } catch (e) {
      _errorMessage = AuthException.from(e).message;
      _status = AuthStatus.unauthenticated;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Sends a Firebase password-reset email. Returns null on success, or an
  /// error message. Does not reveal whether the account exists.
  Future<String?> sendPasswordReset(String identifier) async {
    try {
      await _backend.sendPasswordReset(identifier);
      return null;
    } catch (e) {
      return AuthException.from(e).message;
    }
  }

  // Log user out
  Future<void> logout() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await AlertMonitorService.stopMonitoring();
      await _backend.signOut();
      await AuthSessionCache.clear();
    } finally {
      _user = null;
      _status = AuthStatus.unauthenticated;
      _isLoading = false;
      notifyListeners();
    }
  }

  // Clear any existing error messages
  void clearError() {
    if (_errorMessage != null) {
      _errorMessage = null;
      notifyListeners();
    }
  }
}
