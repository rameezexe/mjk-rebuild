import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/theme.dart';
import 'package:mjk_transport/widgets/app_dropdown.dart';

/// D2: the open menu is the field's width, rounded, and does not shade a row
/// as if it were chosen when nothing is.
void main() {
  Future<void> open(WidgetTester t, String? value) async {
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: AppDropdown<String>(
              key: const Key('field'),
              initialValue: value,
              decoration: const InputDecoration(labelText: 'City *'),
              items: const [
                DropdownMenuItem(value: 'Mumbai', child: Text('Mumbai')),
                DropdownMenuItem(value: 'Delhi', child: Text('Delhi')),
              ],
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await t.tap(find.byKey(const Key('field')));
    await t.pumpAndSettle();
  }

  // The menu's rows; the field's own copy of the chosen value comes first.
  Finder menuRow(String text) => find
      .ancestor(of: find.text(text).last, matching: find.byType(InkWell))
      .first;

  testWidgets('menu is no wider than the field', (t) async {
    await open(t, null);
    final field = t.getRect(find.byType(InputDecorator));
    final row = t.getRect(
      find
          .ancestor(of: menuRow('Delhi'), matching: find.byType(Material))
          .first,
    );
    expect(row.left, greaterThanOrEqualTo(field.left - 0.5));
    expect(row.right, lessThanOrEqualTo(field.right + 0.5));
  });

  testWidgets('menu has rounded corners', (t) async {
    await open(t, null);
    final clipped = find.ancestor(
      of: menuRow('Delhi'),
      matching: find.byWidgetPredicate(
        (w) =>
            w is ClipRRect &&
            w.borderRadius == BorderRadius.circular(12) &&
            w.clipBehavior == Clip.antiAlias,
      ),
    );
    expect(clipped, findsOneWidget);
  });

  Color? shade(WidgetTester t, String text) {
    final ink = find.descendant(of: menuRow(text), matching: find.byType(Ink));
    if (ink.evaluate().isEmpty) return null;
    final d = t.widget<Ink>(ink.first).decoration as BoxDecoration?;
    return d?.color;
  }

  testWidgets('no row is shaded when nothing is chosen', (t) async {
    await open(t, null);
    final c = shade(t, 'Mumbai');
    expect(c == null || c.a == 0, isTrue, reason: 'row 0 shaded: $c');
  });

  testWidgets('the chosen row is shaded', (t) async {
    await open(t, 'Delhi');
    expect(shade(t, 'Delhi'), AppColors.accentSoft);
  });
}
