/// The password policy, in one place so the live checklist, the form validator
/// and any future screen all agree. Mirrors the server's rule
/// (`@IsStrongPassword`): 8+ characters with an upper, a lower, a number and a
/// symbol.
library;

class PasswordRule {
  const PasswordRule(this.label, this.met);
  final String label;
  final bool Function(String) met;
}

final passwordRules = <PasswordRule>[
  PasswordRule('At least 8 characters', (p) => p.length >= 8),
  PasswordRule('An uppercase letter', (p) => RegExp(r'[A-Z]').hasMatch(p)),
  PasswordRule('A lowercase letter', (p) => RegExp(r'[a-z]').hasMatch(p)),
  PasswordRule('A number', (p) => RegExp(r'[0-9]').hasMatch(p)),
  PasswordRule('A symbol', (p) => RegExp(r'[^A-Za-z0-9]').hasMatch(p)),
];

/// True only when every rule passes.
bool passwordIsStrong(String password) =>
    passwordRules.every((rule) => rule.met(password));
