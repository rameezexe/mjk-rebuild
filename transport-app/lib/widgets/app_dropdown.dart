import 'package:flutter/material.dart';

import '../theme.dart';

/// The app's one dropdown field (D2).
///
/// Flutter's stock menu is square-cornered, wider than the field (in a form
/// field it takes the whole field's box and then adds 16 px on the start side
/// and 24 px on the end side, so on a phone it runs edge to edge), and shades
/// row 0 when nothing is chosen yet, because it treats index 0 as "selected" —
/// which reads as a choice already made. This rounds the menu, makes it exactly
/// the field's width (`alignedDropdown` drops that margin), and shades a row
/// only when it really is the current value.
class AppDropdown<T> extends StatelessWidget {
  const AppDropdown({
    super.key,
    required this.initialValue,
    required this.decoration,
    required this.items,
    required this.onChanged,
  });

  final T? initialValue;
  final InputDecoration decoration;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      // The open menu reads its row shading from the theme it was opened
      // under, so this reaches the menu, not the field.
      data: theme.copyWith(
        buttonTheme: theme.buttonTheme.copyWith(alignedDropdown: true),
        focusColor: initialValue == null
            ? Colors.transparent
            : AppColors.accentSoft,
      ),
      child: DropdownButtonFormField<T>(
        initialValue: initialValue,
        decoration: decoration,
        items: items,
        onChanged: onChanged,
        isExpanded: true,
        borderRadius: BorderRadius.circular(12),
        dropdownColor: AppColors.surface,
      ),
    );
  }
}
