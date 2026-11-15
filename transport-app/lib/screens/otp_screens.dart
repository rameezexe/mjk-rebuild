import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/auth.dart';
import '../core/password_rules.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/password_checklist.dart';

/// Shared: a 6-digit code field plus a resend button that cools down for 30s so
/// nobody hammers the mail server, and the person waiting knows the wait is
/// deliberate.
class _ResendTimer {
  Timer? _timer;
  int seconds = 0;

  void start(VoidCallback onTick) {
    _timer?.cancel();
    seconds = 30;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      seconds--;
      if (seconds <= 0) _timer?.cancel();
      onTick();
    });
  }

  void dispose() => _timer?.cancel();
}

/// Confirms the registration code. On success the account moves to
/// "waiting for approval"; the whole auth stack is popped so the status-driven
/// root can take over.
class EmailVerifyScreen extends StatefulWidget {
  const EmailVerifyScreen({super.key, required this.email});
  final String email;

  @override
  State<EmailVerifyScreen> createState() => _EmailVerifyScreenState();
}

class _EmailVerifyScreenState extends State<EmailVerifyScreen> {
  final _code = TextEditingController();
  final _resend = _ResendTimer();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _resend.start(() => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _code.dispose();
    _resend.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    if (_code.text.trim().length != 6) {
      setState(() => _error = 'Enter the 6-digit code from your email.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final api = context.read<ApiClient>();
    final auth = context.read<AuthController>();
    final navigator = Navigator.of(context);
    try {
      await api.post('/auth/verify-email',
          body: {'email': widget.email, 'code': _code.text.trim()});
      if (!mounted) return;
      auth.awaitingApproval(widget.email);
      navigator.popUntil((r) => r.isFirst);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resendCode() async {
    final api = context.read<ApiClient>();
    final messenger = ScaffoldMessenger.of(context);
    _resend.start(() => mounted ? setState(() {}) : null);
    setState(() {});
    try {
      await api.post('/auth/resend-otp',
          body: {'email': widget.email, 'purpose': 'VERIFY_EMAIL'});
      messenger.showSnackBar(const SnackBar(content: Text('New code sent.')));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Confirm your email')),
      body: _OtpBody(
        email: widget.email,
        code: _code,
        error: _error,
        busy: _busy,
        resendSeconds: _resend.seconds,
        onResend: _resendCode,
        onChanged: () => setState(() => _error = null),
        primaryLabel: 'Verify',
        onPrimary: _verify,
      ),
    );
  }
}

/// Forgot-password: enter the emailed code and choose a new password (with the
/// same live checklist as registration).
class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({super.key, required this.email});
  final String email;

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _resend = _ResendTimer();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _resend.start(() => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _code.dispose();
    _password.dispose();
    _confirm.dispose();
    _resend.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_code.text.trim().length != 6) {
      setState(() => _error = 'Enter the 6-digit code from your email.');
      return;
    }
    if (!passwordIsStrong(_password.text)) {
      setState(() => _error = 'Your new password does not meet the rules below.');
      return;
    }
    if (_password.text != _confirm.text) {
      setState(() => _error = 'The two passwords do not match.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final api = context.read<ApiClient>();
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await api.post('/auth/reset-password', body: {
        'email': widget.email,
        'code': _code.text.trim(),
        'password': _password.text,
      });
      if (!mounted) return;
      navigator.pop();
      messenger.showSnackBar(
        const SnackBar(content: Text('Password updated. Please sign in.')),
      );
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resendCode() async {
    final api = context.read<ApiClient>();
    final messenger = ScaffoldMessenger.of(context);
    _resend.start(() => mounted ? setState(() {}) : null);
    setState(() {});
    try {
      await api.post('/auth/resend-otp',
          body: {'email': widget.email, 'purpose': 'RESET'});
      messenger.showSnackBar(const SnackBar(content: Text('New code sent.')));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Reset password')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Enter the code sent to ${widget.email} and choose a new password.',
              style: const TextStyle(color: AppColors.inkSoft),
            ),
            const SizedBox(height: 20),
            _CodeField(controller: _code, onChanged: () => setState(() => _error = null)),
            const SizedBox(height: 16),
            TextField(
              controller: _password,
              obscureText: _obscure,
              // Keeps the rules below in view above the keyboard (C15).
              scrollPadding: const EdgeInsets.fromLTRB(20, 20, 20, 220),
              textInputAction: TextInputAction.next,
              onChanged: (_) => setState(() => _error = null),
              decoration: InputDecoration(
                labelText: 'New password',
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    color: AppColors.inkFaint,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
            const SizedBox(height: 10),
            PasswordChecklist(password: _password.text),
            const SizedBox(height: 14),
            TextField(
              controller: _confirm,
              obscureText: _obscure,
              scrollPadding: const EdgeInsets.fromLTRB(20, 20, 20, 160),
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _busy ? null : _submit(),
              onChanged: (_) => setState(() => _error = null),
              decoration: InputDecoration(
                labelText: 'Confirm new password',
                // Its own eye, as on the box above (C15).
                suffixIcon: IconButton(
                  tooltip: _obscure ? 'Show password' : 'Hide password',
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    color: AppColors.inkFaint,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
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
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Update password'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: _resend.seconds > 0 ? null : _resendCode,
              child: Text(
                _resend.seconds > 0
                    ? 'Resend code in ${_resend.seconds}s'
                    : 'Resend code',
                style: TextStyle(
                  color: _resend.seconds > 0
                      ? AppColors.inkFaint
                      : AppColors.accent,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The body shared by the email-verify screen: intro line, code field, error,
/// primary button, resend.
class _OtpBody extends StatelessWidget {
  const _OtpBody({
    required this.email,
    required this.code,
    required this.error,
    required this.busy,
    required this.resendSeconds,
    required this.onResend,
    required this.onChanged,
    required this.primaryLabel,
    required this.onPrimary,
  });

  final String email;
  final TextEditingController code;
  final String? error;
  final bool busy;
  final int resendSeconds;
  final VoidCallback onResend;
  final VoidCallback onChanged;
  final String primaryLabel;
  final VoidCallback onPrimary;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'We sent a 6-digit code to $email. Enter it below to confirm your '
            'email address.',
            style: const TextStyle(color: AppColors.inkSoft),
          ),
          const SizedBox(height: 20),
          _CodeField(controller: code, onChanged: onChanged),
          if (error != null) ...[
            const SizedBox(height: 16),
            ErrorNote(error!),
          ],
          const SizedBox(height: 22),
          FilledButton(
            onPressed: busy ? null : onPrimary,
            child: busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : Text(primaryLabel),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: resendSeconds > 0 ? null : onResend,
            child: Text(
              resendSeconds > 0 ? 'Resend code in ${resendSeconds}s' : 'Resend code',
              style: TextStyle(
                color:
                    resendSeconds > 0 ? AppColors.inkFaint : AppColors.accent,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CodeField extends StatelessWidget {
  const _CodeField({required this.controller, required this.onChanged});
  final TextEditingController controller;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      textAlign: TextAlign.center,
      maxLength: 6,
      style: const TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        letterSpacing: 8,
      ),
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      onChanged: (_) => onChanged(),
      // A label, not a grey "000000" that looked like a code already typed
      // in (C15).
      decoration: const InputDecoration(
        counterText: '',
        labelText: '6-digit code',
        floatingLabelAlignment: FloatingLabelAlignment.center,
      ),
    );
  }
}
