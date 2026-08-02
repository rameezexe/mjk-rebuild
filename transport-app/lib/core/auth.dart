import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'models.dart';

enum AuthStatus { unknown, signedOut, pendingApproval, signedIn }

/// Holds the session. Mirrors the admin panel: the stored token is never trusted
/// on its own — /auth/me re-checks it against the database on every launch, so a
/// revoked or unapproved account is signed out even if the token hasn't expired.
class AuthController extends ChangeNotifier {
  AuthController(this.api);

  final ApiClient api;

  AuthStatus status = AuthStatus.unknown;
  CurrentUser? user;
  String? pendingEmail;

  Future<void> restore() async {
    final token = await api.token;
    if (token == null) {
      _set(AuthStatus.signedOut);
      return;
    }
    try {
      final me = await api.get('/auth/me') as Map<String, dynamic>;
      user = CurrentUser.fromJson(me);
      _set(AuthStatus.signedIn);
    } on ApiException {
      await api.setToken(null);
      _set(AuthStatus.signedOut);
    }
  }

  Future<void> signIn(String email, String password) async {
    try {
      final res = await api.post('/auth/login', body: {
        'email': email.trim(),
        'password': password,
      }) as Map<String, dynamic>;

      await api.setToken(res['accessToken'] as String);

      // The login payload has no regions on it; /auth/me does, and the profile
      // screen needs them to explain why the patient list is scoped.
      try {
        final me = await api.get('/auth/me') as Map<String, dynamic>;
        user = CurrentUser.fromJson(me);
      } on ApiException {
        user = CurrentUser.fromJson(res['user'] as Map<String, dynamic>);
      }
      _set(AuthStatus.signedIn);
    } on ApiException catch (e) {
      // 403 is the admin-approval gate, not a wrong password — say so plainly.
      if (e.isPendingApproval) {
        pendingEmail = email.trim();
        _set(AuthStatus.pendingApproval);
        return;
      }
      rethrow;
    }
  }

  Future<void> register({
    required String name,
    required String email,
    required String password,
  }) async {
    await api.post('/auth/register', body: {
      'name': name.trim(),
      'email': email.trim(),
      'password': password,
    });
    pendingEmail = email.trim();
    _set(AuthStatus.pendingApproval);
  }

  Future<void> signOut() async {
    await api.setToken(null);
    user = null;
    pendingEmail = null;
    _set(AuthStatus.signedOut);
  }

  void backToSignIn() => _set(AuthStatus.signedOut);

  void _set(AuthStatus next) {
    status = next;
    notifyListeners();
  }
}
