import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/screens/tutorial_screen.dart';
import 'package:mjk_transport/theme.dart';

/// The "How it works" guide: eight cards, opens once per phone, and from the
/// menu any time.
void main() {
  Widget app() => MaterialApp(
    theme: buildTheme(),
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => showTutorialIfFirstTime(context),
          child: const Text('home'),
        ),
      ),
    ),
  );

  testWidgets('Next walks every card, Done closes it', (t) async {
    FlutterSecureStorage.setMockInitialValues({});
    await t.pumpWidget(app());
    await t.tap(find.text('home'));
    await t.pumpAndSettle();
    for (final card in tutorialCards) {
      expect(find.text(card.title), findsOneWidget);
      if (card != tutorialCards.last) {
        await t.tap(find.text('Next'));
        await t.pumpAndSettle();
      }
    }
    expect(find.text('Skip'), findsNothing);
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('opens only the first time on a phone', (t) async {
    FlutterSecureStorage.setMockInitialValues({});
    await t.pumpWidget(app());
    await t.tap(find.text('home'));
    await t.pumpAndSettle();
    expect(find.text('How it works'), findsOneWidget);
    await t.tap(find.text('Skip'));
    await t.pumpAndSettle();

    await t.tap(find.text('home'));
    await t.pumpAndSettle();
    expect(find.text('How it works'), findsNothing);
  });

  test('every card has its screenshot in the app', () {
    for (final card in tutorialCards) {
      expect(File(card.image).existsSync(), isTrue, reason: card.image);
    }
  });
}
