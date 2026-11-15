import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/theme.dart';

void main() {
  testWidgets('popups are white with a bold title (D1)', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => const AlertDialog(
                title: Text('Title'),
                content: Text('Body'),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();

    final material = t.widget<Material>(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(material.color, AppColors.surface);
    expect(material.surfaceTintColor, Colors.transparent);

    final title = t.widget<RichText>(
      find
          .descendant(of: find.text('Title'), matching: find.byType(RichText))
          .first,
    );
    expect(title.text.style!.fontWeight, FontWeight.w700);
  });
}
