import 'package:flutter/material.dart';

import '../core/password_rules.dart';
import '../theme.dart';

/// A live checklist of the password rules. Each item turns from a grey dot to a
/// green tick the moment the typed password satisfies it, so the rider sees
/// exactly what is still missing instead of hitting a wall on submit.
class PasswordChecklist extends StatelessWidget {
  const PasswordChecklist({super.key, required this.password});

  final String password;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: passwordRules.map((rule) {
        final met = rule.met(password);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              Icon(
                met ? Icons.check_circle : Icons.circle_outlined,
                size: 15,
                color: met ? AppColors.ok : AppColors.inkFaint,
              ),
              const SizedBox(width: 8),
              Text(
                rule.label,
                style: TextStyle(
                  fontSize: 12,
                  color: met ? AppColors.ok : AppColors.inkSoft,
                  fontWeight: met ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}
