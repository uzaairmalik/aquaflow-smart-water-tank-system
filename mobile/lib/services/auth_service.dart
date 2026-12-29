// lib/services/auth_service.dart
// Authentication via Firebase Authentication (credentials, password hashing,
// sessions, password reset) + Cloud Firestore (user profile & role).
//
// The Flask backend has no auth endpoints (/auth/* return 404), so accounts
// live in Firebase. Sensor/pump API calls are unchanged.
//
// Firestore layout (rules: firebase/firestore.rules):
//   users/{uid}           { email, username, role: 'user' | 'admin', createdAt }
//   usernames/{username}  { uid, email }   -> lets people sign in by username

import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/auth_config.dart';
import '../models/auth_user.dart';
import 'firebase_bootstrap.dart';

/// User-facing authentication error.
class AuthException implements Exception {
  final String code;
  final String message;

  const AuthException(this.code, this.message);

  bool get isNetwork => code == 'network-request-failed' || code == 'unavailable';

  @override
  String toString() => message;

  /// Maps Firebase Auth / Firestore error codes to clear messages.
  factory AuthException.fromCode(String code, [String? fallback]) {
    switch (code) {
      case 'invalid-email':
        return AuthException(code, 'That email address is not valid.');
      case 'user-disabled':
        return AuthException(code, 'This account has been disabled. Contact the admin.');
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
      case 'INVALID_LOGIN_CREDENTIALS':
        return AuthException('invalid-credential', 'Incorrect email/username or password.');
      case 'too-many-requests':
        return AuthException(code, 'Too many attempts. Please wait a few minutes and try again.');
      case 'network-request-failed':
      case 'unavailable':
      case 'deadline-exceeded':
        return AuthException('network-request-failed', 'No internet connection. Check your network and try again.');
      case 'email-already-in-use':
        return AuthException(code, 'That email is already registered. Try logging in.');
      case 'weak-password':
        return AuthException(code, 'Password is too weak. Use at least ${AuthConfig.minPasswordLength} characters.');
      case 'username-taken':
        return AuthException(code, 'That username is already taken. Try another.');
      case 'username-not-found':
        return AuthException(code, 'No account found with that username.');
      case 'operation-not-allowed':
      case 'configuration-not-found':
        return AuthException(code, 'Email/password sign-in is not enabled in Firebase yet (see docs/FIREBASE_AUTH_SETUP.md).');
      case 'permission-denied':
        return AuthException(code, 'The account database rejected the request. Check the Firestore rules (see docs/FIREBASE_AUTH_SETUP.md).');
      default:
        return AuthException(code, fallback ?? 'Something went wrong. Please try again.');
    }
  }

  static AuthException from(Object error) {
    if (error is AuthException) return error;
    if (error is FirebaseAuthException) return AuthException.fromCode(error.code, error.message);
    if (error is FirebaseException) return AuthException.fromCode(error.code, error.message);
    if (error is TimeoutException) return AuthException.fromCode('network-request-failed');
    return AuthException('unknown', 'Something went wrong. Please try again.');
  }
}

/// Abstraction so the provider can be tested without Firebase.
abstract class AuthBackend {
  /// Restores a signed-in Firebase user on app start (null if none).
  Future<AuthUser?> restoreSession();
  Future<AuthUser> signIn(String identifier, String password);
  Future<AuthUser> register(String email, String username, String password);
  Future<void> sendPasswordReset(String identifier);
  Future<void> signOut();
}

class FirebaseAuthService implements AuthBackend {
  static const Duration _timeout = Duration(seconds: 12);

  FirebaseAuth get _auth => FirebaseAuth.instance;
  FirebaseFirestore get _db => FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _users =>
      _db.collection(AuthConfig.usersCollection);
  CollectionReference<Map<String, dynamic>> get _usernames =>
      _db.collection(AuthConfig.usernamesCollection);

  @override
  Future<AuthUser?> restoreSession() async {
    await FirebaseBootstrap.ensureInitialized();
    // Firebase restores the persisted user asynchronously on cold start.
    final user = _auth.currentUser ??
        await _auth.authStateChanges().first.timeout(
              const Duration(seconds: 3),
              onTimeout: () => null,
            );
    if (user == null) return null;
    try {
      return await _loadOrCreateProfile(user);
    } catch (e) {
      debugPrint('Auth: profile load failed on restore ($e), using cached profile');
      return AuthSessionCache.cachedFor(user.uid) ??
          AuthUser(
            email: user.email ?? '',
            username: _defaultUsername(user.email ?? ''),
            role: _isAdminEmail(user.email) ? 'admin' : 'user',
            token: user.uid,
          );
    }
  }

  @override
  Future<AuthUser> signIn(String identifier, String password) async {
    try {
      await FirebaseBootstrap.ensureInitialized();
      final email = await _resolveEmail(identifier);
      final cred = await _auth
          .signInWithEmailAndPassword(email: email, password: password)
          .timeout(_timeout);
      return await _loadOrCreateProfile(cred.user!);
    } catch (e) {
      throw AuthException.from(e);
    }
  }

  @override
  Future<AuthUser> register(String email, String username, String password) async {
    final cleanEmail = email.trim().toLowerCase();
    final cleanUsername = username.trim().toLowerCase();
    if (!AuthConfig.usernamePattern.hasMatch(cleanUsername)) {
      throw const AuthException('invalid-username',
          'Usernames use 3-30 lowercase letters, numbers, "_" or ".".');
    }
    if (cleanUsername == AuthConfig.adminUsername && !_isAdminEmail(cleanEmail)) {
      throw AuthException.fromCode('username-taken');
    }

    UserCredential? cred;
    try {
      await FirebaseBootstrap.ensureInitialized();

      // Fail fast (before creating an account) if the username is taken.
      final existing = await _usernames.doc(cleanUsername).get().timeout(_timeout);
      if (existing.exists) throw AuthException.fromCode('username-taken');

      cred = await _auth
          .createUserWithEmailAndPassword(email: cleanEmail, password: password)
          .timeout(_timeout);
      final uid = cred.user!.uid;
      final role = _isAdminEmail(cleanEmail) ? 'admin' : 'user';

      // Atomically claim the username and create the profile.
      await _db.runTransaction((tx) async {
        final nameRef = _usernames.doc(cleanUsername);
        final snap = await tx.get(nameRef);
        if (snap.exists) throw AuthException.fromCode('username-taken');
        tx.set(nameRef, {'uid': uid, 'email': cleanEmail});
        tx.set(_users.doc(uid), {
          'email': cleanEmail,
          'username': cleanUsername,
          'role': role,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }).timeout(_timeout);

      final user = AuthUser(email: cleanEmail, username: cleanUsername, role: role, token: uid);
      await AuthSessionCache.save(user);
      return user;
    } catch (e) {
      // Roll back a half-created account so the email can be used again.
      if (cred?.user != null) {
        try {
          await cred!.user!.delete();
        } catch (_) {}
      }
      throw AuthException.from(e);
    }
  }

  @override
  Future<void> sendPasswordReset(String identifier) async {
    try {
      await FirebaseBootstrap.ensureInitialized();
      final email = await _resolveEmail(identifier);
      await _auth.sendPasswordResetEmail(email: email).timeout(_timeout);
    } on AuthException catch (e) {
      // Don't reveal whether a username exists.
      if (e.code == 'username-not-found') return;
      rethrow;
    } catch (e) {
      final mapped = AuthException.from(e);
      if (mapped.code == 'invalid-credential') return; // user-not-found: stay silent
      throw mapped;
    }
  }

  @override
  Future<void> signOut() async {
    try {
      if (Firebase.apps.isNotEmpty) await _auth.signOut();
    } catch (e) {
      debugPrint('Auth: signOut failed: $e');
    }
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  static bool _isAdminEmail(String? email) =>
      (email ?? '').trim().toLowerCase() == AuthConfig.adminEmail;

  static String _defaultUsername(String email) {
    if (_isAdminEmail(email)) return AuthConfig.adminUsername;
    final local = email.split('@').first.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_.]'), '');
    return local.isEmpty ? 'user' : local;
  }

  /// Email as typed, or the email registered for a username.
  Future<String> _resolveEmail(String identifier) async {
    final id = identifier.trim().toLowerCase();
    if (id.contains('@')) return id;
    if (id == AuthConfig.adminUsername) return AuthConfig.adminEmail;
    final doc = await _usernames.doc(id).get().timeout(_timeout);
    final email = doc.data()?['email']?.toString();
    if (!doc.exists || email == null || email.isEmpty) {
      throw AuthException.fromCode('username-not-found');
    }
    return email;
  }

  /// Reads users/{uid}; creates it on first sign-in for accounts made in the
  /// Firebase console (e.g. the admin). Role 'admin' is only ever assigned to
  /// [AuthConfig.adminEmail] (also enforced by the Firestore rules).
  Future<AuthUser> _loadOrCreateProfile(User user) async {
    final ref = _users.doc(user.uid);
    DocumentSnapshot<Map<String, dynamic>> snap;
    try {
      snap = await ref.get().timeout(_timeout);
    } catch (_) {
      snap = await ref.get(const GetOptions(source: Source.cache));
    }

    final email = (user.email ?? '').toLowerCase();
    AuthUser profile;
    if (snap.exists) {
      final d = snap.data()!;
      profile = AuthUser(
        email: d['email']?.toString() ?? email,
        username: d['username']?.toString() ?? _defaultUsername(email),
        role: d['role']?.toString() == 'admin' ? 'admin' : 'user',
        token: user.uid,
      );
    } else {
      final username = _defaultUsername(email);
      final role = _isAdminEmail(email) ? 'admin' : 'user';
      await ref.set({
        'email': email,
        'username': username,
        'role': role,
        'createdAt': FieldValue.serverTimestamp(),
      }).timeout(_timeout);
      // Best effort: reserve the username for username sign-in.
      try {
        final nameRef = _usernames.doc(username);
        if (!(await nameRef.get()).exists) {
          await nameRef.set({'uid': user.uid, 'email': email});
        }
      } catch (_) {}
      profile = AuthUser(email: email, username: username, role: role, token: user.uid);
    }
    await AuthSessionCache.save(profile);
    return profile;
  }
}

/// Small SharedPreferences cache of the signed-in profile (for offline start)
/// and the built-in offline admin session.
class AuthSessionCache {
  static const String _keyToken = 'auth_token';
  static const String _keyEmail = 'auth_email';
  static const String _keyUsername = 'auth_username';
  static const String _keyRole = 'auth_role';

  static AuthUser? _memory;

  static Future<void> save(AuthUser user) async {
    _memory = user;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyToken, user.token ?? '');
    await prefs.setString(_keyEmail, user.email);
    await prefs.setString(_keyUsername, user.username);
    await prefs.setString(_keyRole, user.role);
  }

  static Future<AuthUser?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final email = prefs.getString(_keyEmail);
    final username = prefs.getString(_keyUsername);
    final role = prefs.getString(_keyRole);
    if (email == null || username == null || role == null) return null;
    _memory = AuthUser.fromPrefs(
      email: email,
      username: username,
      role: role,
      token: prefs.getString(_keyToken) ?? '',
    );
    return _memory;
  }

  /// Cached profile for [uid] (loaded by [load]).
  static AuthUser? cachedFor(String uid) => _memory?.token == uid ? _memory : null;

  static Future<void> clear() async {
    _memory = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyToken);
    await prefs.remove(_keyEmail);
    await prefs.remove(_keyUsername);
    await prefs.remove(_keyRole);
  }

  // ── Built-in offline admin ────────────────────────────────────────────────

  static AuthUser? tryOfflineAdmin(String identifier, String password) {
    if (!AuthConfig.allowOfflineAdmin) return null;
    final id = identifier.trim().toLowerCase();
    if ((id == AuthConfig.adminUsername || id == AuthConfig.adminEmail) &&
        password == AuthConfig.offlineAdminPassword) {
      return const AuthUser(
        email: AuthConfig.adminEmail,
        username: AuthConfig.adminUsername,
        role: 'admin',
        token: null, // empty token marks the offline admin session
      );
    }
    return null;
  }

  static bool isOfflineAdminSession(AuthUser u) =>
      AuthConfig.allowOfflineAdmin && u.role == 'admin' && !u.hasServerToken;
}
