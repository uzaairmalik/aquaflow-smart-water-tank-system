// Tests for the Firebase-based authentication flow (with a fake backend):
// login/register/logout, offline admin fallback, session restore, error text.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:aquaflow_mobile/config/auth_config.dart';
import 'package:aquaflow_mobile/models/auth_user.dart';
import 'package:aquaflow_mobile/providers/auth_provider.dart';
import 'package:aquaflow_mobile/services/auth_service.dart';

class FakeBackend implements AuthBackend {
  final Map<String, (String password, AuthUser user)> accounts = {};
  AuthUser? signedIn;
  AuthException? failWith;
  final List<String> resetRequests = [];

  @override
  Future<AuthUser?> restoreSession() async => signedIn;

  @override
  Future<AuthUser> signIn(String identifier, String password) async {
    if (failWith != null) throw failWith!;
    final id = identifier.trim().toLowerCase();
    final match = accounts.values.where(
      (a) => a.$2.email == id || a.$2.username == id,
    );
    if (match.isEmpty || match.first.$1 != password) {
      throw AuthException.fromCode('invalid-credential');
    }
    return signedIn = match.first.$2;
  }

  @override
  Future<AuthUser> register(String email, String username, String password) async {
    if (failWith != null) throw failWith!;
    if (accounts.containsKey(email)) throw AuthException.fromCode('email-already-in-use');
    if (accounts.values.any((a) => a.$2.username == username)) {
      throw AuthException.fromCode('username-taken');
    }
    final user = AuthUser(email: email, username: username, role: 'user', token: 'uid-$username');
    accounts[email] = (password, user);
    return signedIn = user;
  }

  @override
  Future<void> sendPasswordReset(String identifier) async {
    if (failWith != null) throw failWith!;
    resetRequests.add(identifier);
  }

  @override
  Future<void> signOut() async => signedIn = null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('register creates a normal user and signs in', () async {
    final backend = FakeBackend();
    final auth = AuthProvider(backend: backend);

    await auth.register('sara@example.com', 'sara', 'secret12');

    expect(auth.status, AuthStatus.authenticated);
    expect(auth.user!.username, 'sara');
    expect(auth.user!.isAdmin, isFalse);
    expect(auth.isOfflineSession, isFalse);
  });

  test('register surfaces friendly errors', () async {
    final backend = FakeBackend();
    final auth = AuthProvider(backend: backend);
    await auth.register('sara@example.com', 'sara', 'secret12');
    await auth.logout();

    await auth.register('other@example.com', 'sara', 'secret12');
    expect(auth.status, AuthStatus.unauthenticated);
    expect(auth.errorMessage, contains('username is already taken'));

    await auth.register('sara@example.com', 'sara2', 'secret12');
    expect(auth.errorMessage, contains('already registered'));
  });

  test('login by email or username; wrong password is rejected', () async {
    final backend = FakeBackend();
    final auth = AuthProvider(backend: backend);
    await auth.register('sara@example.com', 'sara', 'secret12');
    await auth.logout();
    expect(auth.status, AuthStatus.unauthenticated);
    expect(auth.user, isNull);

    await auth.login('sara', 'wrong-pass');
    expect(auth.status, AuthStatus.unauthenticated);
    expect(auth.errorMessage, 'Incorrect email/username or password.');

    await auth.login('SARA@example.com ', 'secret12');
    expect(auth.status, AuthStatus.authenticated);
    expect(auth.errorMessage, isNull);
  });

  test('built-in admin still works when Firebase is unreachable', () async {
    final backend = FakeBackend()..failWith = AuthException.fromCode('network-request-failed');
    final auth = AuthProvider(backend: backend);

    await auth.login('admin', AuthConfig.offlineAdminPassword);

    expect(auth.status, AuthStatus.authenticated);
    expect(auth.user!.isAdmin, isTrue);
    expect(auth.isOfflineSession, AuthConfig.allowOfflineAdmin);
  });

  test('non-admin users get the real error when Firebase is unreachable', () async {
    final backend = FakeBackend()..failWith = AuthException.fromCode('network-request-failed');
    final auth = AuthProvider(backend: backend);

    await auth.login('sara', 'secret12');

    expect(auth.status, AuthStatus.unauthenticated);
    expect(auth.errorMessage, contains('No internet connection'));
  });

  test('session restore: Firebase user, offline admin, or logged out', () async {
    final backend = FakeBackend();
    backend.signedIn = const AuthUser(
      email: 'sara@example.com', username: 'sara', role: 'user', token: 'uid-sara');
    final restored = AuthProvider(backend: backend);
    await restored.checkStoredSession();
    expect(restored.status, AuthStatus.authenticated);
    expect(restored.user!.username, 'sara');

    // Offline admin session survives a restart.
    SharedPreferences.setMockInitialValues({});
    final offline = AuthProvider(backend: FakeBackend()..failWith = AuthException.fromCode('unavailable'));
    await offline.login('admin', AuthConfig.offlineAdminPassword);
    final afterRestart = AuthProvider(backend: FakeBackend());
    await afterRestart.checkStoredSession();
    expect(afterRestart.status, AuthStatus.authenticated);
    expect(afterRestart.user!.isAdmin, isTrue);

    // A stale non-admin cache with no Firebase session is cleared.
    SharedPreferences.setMockInitialValues({
      'flutter.auth_token': 'old-backend-token',
      'flutter.auth_email': 'x@example.com',
      'flutter.auth_username': 'x',
      'flutter.auth_role': 'admin',
    });
    final stale = AuthProvider(backend: FakeBackend());
    await stale.checkStoredSession();
    expect(stale.status, AuthStatus.unauthenticated);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('auth_role'), isNull);
  });

  test('password reset delegates and reports errors', () async {
    final backend = FakeBackend();
    final auth = AuthProvider(backend: backend);
    expect(await auth.sendPasswordReset('sara'), isNull);
    expect(backend.resetRequests, ['sara']);

    backend.failWith = AuthException.fromCode('too-many-requests');
    expect(await auth.sendPasswordReset('sara'), contains('Too many attempts'));
  });

  test('Firebase error codes map to clear messages', () {
    expect(AuthException.fromCode('INVALID_LOGIN_CREDENTIALS').message,
        'Incorrect email/username or password.');
    expect(AuthException.fromCode('operation-not-allowed').message, contains('not enabled in Firebase'));
    expect(AuthException.fromCode('permission-denied').message, contains('Firestore rules'));
    expect(AuthException.fromCode('weak-password').message, contains('at least 6'));
    expect(AuthException.fromCode('network-request-failed').isNetwork, isTrue);
  });

  test('username rule matches the Firestore rule', () {
    expect(AuthConfig.usernamePattern.hasMatch('rooftop_admin'), isTrue);
    expect(AuthConfig.usernamePattern.hasMatch('sara.k'), isTrue);
    expect(AuthConfig.usernamePattern.hasMatch('ab'), isFalse);
    expect(AuthConfig.usernamePattern.hasMatch('Has Space'), isFalse);
  });
}
