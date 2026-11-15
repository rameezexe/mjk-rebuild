import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/auth.dart';
import '../core/password_rules.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/password_checklist.dart';
import 'otp_screens.dart';

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  /// Replaced when switching between sign-in and create-account, so neither
  /// form inherits the other's errors (B8). Typed text lives in the
  /// controllers and is kept.
  var _form = GlobalKey<FormState>();

  /// A submit has failed validation: from then on each box re-checks as the
  /// rider types, so a fixed field loses its error at once (B8).
  bool _triedOnce = false;
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();

  bool _registering = false;
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  /// The email last signed in with on this phone, filled in again after
  /// sign-out (C15). Only the address; the password is never kept.
  static const _lastEmailKey = 'mjk.lastEmail';
  static const _prefs = FlutterSecureStorage();

  /// Room kept below a box the keyboard opens on: enough for the password
  /// rules under the password box, and for the button under the last box
  /// (C15), which the keyboard used to cover.
  static const _roomBelow = EdgeInsets.fromLTRB(20, 20, 20, 220);

  @override
  void initState() {
    super.initState();
    // "Your session expired" -- the rider did not ask to be here.
    _error = context.read<AuthController>().signedOutMessage;
    _prefs.read(key: _lastEmailKey).then((email) {
      if (mounted && email != null && _email.text.isEmpty) {
        setState(() => _email.text = email);
      }
    }).catchError((_) {});
  }

  Widget _eye() => IconButton(
        tooltip: _obscure ? 'Show password' : 'Hide password',
        icon: Icon(
          _obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          color: AppColors.inkFaint,
        ),
        onPressed: () => setState(() => _obscure = !_obscure),
      );

  /// Emails a 6-digit reset code, then opens the code + new-password screen.
  Future<void> _forgotPassword() async {
    final controller = TextEditingController(text: _email.text);
    final send = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset password'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Enter your email and we will send a 6-digit code to reset your '
              'password.',
              style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
            ),
            const SizedBox(height: 14),
            // Wraps, so a long address shows whole in this narrow popup (A12).
            TextField(
              controller: controller,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              minLines: 1,
              maxLines: 3,
              textInputAction: TextInputAction.done,
              inputFormatters: [FilteringTextInputFormatter.deny('\n')],
              decoration: const InputDecoration(labelText: 'Email'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(minimumSize: const Size(90, 42)),
            child: const Text('Send code'),
          ),
        ],
      ),
    );

    if (send != true || !mounted) return;
    final email = controller.text.trim();
    if (email.isEmpty) return;

    final api = context.read<ApiClient>();
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final res = await api.post('/auth/forgot-password-otp',
          body: {'email': email}) as Map<String, dynamic>;
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text(res['message'] as String)),
      );
      await navigator.push(
        MaterialPageRoute(builder: (_) => ResetPasswordScreen(email: email)),
      );
    } on ApiException catch (e) {
      if (mounted) await showMessage(context, e.message);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  /// The server's wording for a wrong email or password, which riders read
  /// as jargon. Matched exactly: other 401 reasons ("Email not verified…")
  /// are already plain and are shown as sent.
  static String _plain(String message) =>
      message == 'Invalid credentials' ? 'Wrong email or password.' : message;

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) {
      setState(() => _triedOnce = true);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });

    final auth = context.read<AuthController>();
    final navigator = Navigator.of(context);
    try {
      if (_registering) {
        final email = await auth.register(
          name: _name.text,
          email: _email.text,
          password: _password.text,
        );
        if (!mounted) return;
        // The account exists but is unverified; confirm the email before it
        // reaches an admin.
        await navigator.push(
          MaterialPageRoute(builder: (_) => EmailVerifyScreen(email: email)),
        );
      } else {
        await auth.signIn(_email.text, _password.text);
        _prefs
            .write(key: _lastEmailKey, value: _email.text.trim())
            .catchError((_) {});
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = _plain(e.message));
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Something went wrong. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                autovalidateMode: _triedOnce
                    ? AutovalidateMode.onUserInteraction
                    : AutovalidateMode.disabled,
                // The server's answer was about what was typed before; once
                // the rider edits, it no longer applies.
                onChanged: () {
                  if (_error != null) setState(() => _error = null);
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: AppColors.accent,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          'M',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 26,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'MJK Transport',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _registering
                          ? 'Create an account to get started'
                          : 'Sign in to start your run',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.inkSoft),
                    ),
                    const SizedBox(height: 28),

                    if (_registering) ...[
                      TextFormField(
                        key: const ValueKey('name'),
                        controller: _name,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(labelText: 'Full name'),
                        validator: (v) => (v == null || v.trim().length < 2)
                            ? 'Enter your name'
                            : null,
                      ),
                      const SizedBox(height: 14),
                    ],

                    TextFormField(
                      key: const ValueKey('email'),
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(labelText: 'Email'),
                      validator: (v) => (v == null || !v.contains('@'))
                          ? 'Enter a valid email'
                          : null,
                    ),
                    const SizedBox(height: 14),

                    TextFormField(
                      key: const ValueKey('password'),
                      controller: _password,
                      obscureText: _obscure,
                      scrollPadding: _roomBelow,
                      // Signing in, this is the last box: Done signs in.
                      textInputAction: _registering
                          ? TextInputAction.next
                          : TextInputAction.done,
                      onFieldSubmitted: _registering ? null : (_) => _submit(),
                      onChanged: _registering
                          ? (_) => setState(() {})
                          : null,
                      decoration: InputDecoration(
                        labelText: 'Password',
                        suffixIcon: _eye(),
                      ),
                      validator: (v) {
                        if (v == null || v.isEmpty) return 'Enter your password';
                        if (_registering && !passwordIsStrong(v)) {
                          return 'Password does not meet the rules below';
                        }
                        return null;
                      },
                    ),

                    if (_registering) ...[
                      const SizedBox(height: 10),
                      PasswordChecklist(password: _password.text),
                      const SizedBox(height: 14),
                      TextFormField(
                        key: const ValueKey('confirm'),
                        controller: _confirm,
                        obscureText: _obscure,
                        scrollPadding: _roomBelow,
                        textInputAction: TextInputAction.done,
                        onFieldSubmitted: (_) => _submit(),
                        decoration: InputDecoration(
                            labelText: 'Confirm password',
                            suffixIcon: _eye()),
                        validator: (v) => v != _password.text
                            ? 'Passwords do not match'
                            : null,
                      ),
                    ],

                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      ErrorNote(_error!),
                    ],

                    const SizedBox(height: 22),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(_registering ? 'Create account' : 'Sign in'),
                    ),
                    const SizedBox(height: 10),
                    if (!_registering)
                      TextButton(
                        onPressed: _busy ? null : _forgotPassword,
                        child: const Text(
                          'Forgot password?',
                          style: TextStyle(color: AppColors.accent),
                        ),
                      ),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _registering = !_registering;
                                _error = null;
                                _triedOnce = false;
                                _form = GlobalKey<FormState>();
                              }),
                      child: Text(
                        _registering
                            ? 'I already have an account'
                            : 'Create an account',
                        style: const TextStyle(color: AppColors.accent),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'New accounts need administrator approval before first sign in.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.inkFaint, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shown when the account exists but an admin has not approved it yet — the same
/// gate the old app had, but saying clearly what happens next.
class PendingApprovalScreen extends StatelessWidget {
  const PendingApprovalScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.hourglass_top_rounded,
                  size: 48, color: AppColors.warn),
              const SizedBox(height: 18),
              const Text(
                'Waiting for approval',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                auth.pendingEmail == null
                    ? 'An administrator needs to approve your account before you can sign in.'
                    : 'An administrator needs to approve ${auth.pendingEmail} before you can sign in. '
                        'You will be able to sign in as soon as that is done.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.inkSoft, height: 1.4),
              ),
              const SizedBox(height: 28),
              OutlinedButton(
                onPressed: () => context.read<AuthController>().backToSignIn(),
                child: const Text('Back to sign in'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
