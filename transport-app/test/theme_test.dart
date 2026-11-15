import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/main.dart';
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

  // D3: white status-bar icons vanished on the near-white sign-in screen.
  // MaterialApp sets dark icons only when it builds; after that the status
  // bar keeps whatever the last blue header set. Signing out swaps home for
  // sign-in inside the same app, so the white icons stayed.
  testWidgets('swapping a blue header for sign-in turns the icons dark', (
    t,
  ) async {
    final signedIn = ValueNotifier(true);
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        builder: darkStatusBarByDefault,
        home: ValueListenableBuilder<bool>(
          valueListenable: signedIn,
          builder: (_, inside, _) => inside
              ? Scaffold(appBar: AppBar(title: const Text('Home')))
              : const Scaffold(body: Text('Sign in')),
        ),
      ),
    );
    await t.pump();
    expect(SystemChrome.latestStyle?.statusBarIconBrightness, Brightness.light);

    signedIn.value = false;
    await t.pump();
    await t.pump();
    expect(SystemChrome.latestStyle?.statusBarIconBrightness, Brightness.dark);
  });
}
