import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'local_cache.dart';
import 'models.dart';

enum AuthStatus { unknown, signedOut, pendingApproval, signedIn }

/// Holds the session. Mirrors the admin panel: the stored token is never trusted
/// on its own — /auth/me re-checks it against the database on every launch, so a
/// revoked or unapproved account is signed out even if the token hasn't expired.
class AuthController extends ChangeNotifier {
  AuthController(this.api) {
    api.onUnauthorized = _sessionExpired;
  }

  final ApiClient api;

  AuthStatus status = AuthStatus.unknown;
  CurrentUser? user;
  String? pendingEmail;

  /// Why the rider is looking at the sign-in screen, when it was not their
  /// choice. Shown once, then cleared by the next sign-in.
  String? signedOutMessage;

  /// True once the token is within 30 minutes of expiry. The home screen shows
  /// a banner so the courier can re-login before it hits them mid-collection.
  bool sessionExpiringSoon = false;

  Timer? _expiryTimer;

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
      _scheduleExpiryWarning();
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

      try {
        final me = await api.get('/auth/me') as Map<String, dynamic>;
        user = CurrentUser.fromJson(me);
      } on ApiException {
        user = CurrentUser.fromJson(res['user'] as Map<String, dynamic>);
      }
      sessionExpiringSoon = false;
      signedOutMessage = null;
      _set(AuthStatus.signedIn);
      _scheduleExpiryWarning();
    } on ApiException catch (e) {
      if (e.isPendingApproval) {
        pendingEmail = email.trim();
        _set(AuthStatus.pendingApproval);
        return;
      }
      rethrow;
    }
  }

  /// Creates the account and triggers the email code. The caller then takes the
  /// rider to the code screen; the account is not pending-approval until the
  /// email is confirmed. Returns the email the server recorded.
  Future<String> register({
    required String name,
    required String email,
    required String password,
  }) async {
    final res = await api.post('/auth/register', body: {
      'name': name.trim(),
      'email': email.trim(),
      'password': password,
    }) as Map<String, dynamic>;
    return (res['email'] as String?) ?? email.trim();
  }

  /// The email code was confirmed — the account now waits on an admin.
  void awaitingApproval(String email) {
    pendingEmail = email;
    _set(AuthStatus.pendingApproval);
  }

  Future<void> signOut() async {
    _expiryTimer?.cancel();
    await api.setToken(null);
    await LocalCache.instance.clear();
    user = null;
    pendingEmail = null;
    sessionExpiringSoon = false;
    _set(AuthStatus.signedOut);
  }

  void backToSignIn() => _set(AuthStatus.signedOut);

  /// The server refused the token: it expired (30 days by default) or the
  /// account was revoked. Without this every action failed with a bare
  /// "Unauthorized" and nothing told the rider what to do.
  ///
  /// Signing out does not touch a collection in progress: the draft lives in
  /// [DraftStore]'s own directory, not in [LocalCache], so the resume card is
  /// waiting after the rider signs back in.
  void _sessionExpired() {
    // Several requests in flight can all come back 401; sign out once.
    if (status != AuthStatus.signedIn && status != AuthStatus.unknown) return;
    signedOutMessage = 'Your session expired. Please sign in again.';
    unawaited(signOut());
  }

  /// Schedules a timer to flip [sessionExpiringSoon] 30 minutes before the
  /// token expires so the home screen can show a re-login banner.
  void _scheduleExpiryWarning() {
    _expiryTimer?.cancel();
    final exp = api.tokenExpiresAt;
    if (exp == null) return;
    final warnAt = exp.subtract(const Duration(minutes: 30));
    final delay = warnAt.difference(DateTime.now());
    if (delay.isNegative) {
      // Already inside the warning window.
      sessionExpiringSoon = true;
      notifyListeners();
      return;
    }
    _expiryTimer = Timer(delay, () {
      sessionExpiringSoon = true;
      notifyListeners();
    });
  }

  void _set(AuthStatus next) {
    status = next;
    notifyListeners();
  }
}
