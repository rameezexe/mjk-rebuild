import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/theme.dart';
import 'package:mjk_transport/widgets/signature_board.dart';
import 'package:signature/signature.dart';

/// A6: a stray stroke can be taken back without losing the signature.
void main() {
  late SignatureController controller;

  setUp(() => controller = SignatureController(penColor: Colors.white));
  tearDown(() => controller.dispose());

  Future<void> pump(WidgetTester t) => t.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SignatureBoard(
              controller: controller,
              now: DateTime(2026, 11, 15, 10),
              onCleared: () {},
            ),
          ],
        ),
      ),
    ),
  );

  final pad = find.byType(Signature);

  testWidgets('signs straight away, with no tap first', (t) async {
    await pump(t);
    expect(find.text('Sign here'), findsOneWidget);
    await t.drag(pad, const Offset(60, 40));
    await t.pump();
    expect(controller.isNotEmpty, isTrue);
    expect(find.text('Sign here'), findsNothing);
  });

  testWidgets('Undo removes only the last stroke', (t) async {
    await pump(t);
    await t.drag(pad, const Offset(60, 40));
    await t.pump();
    final first = List.of(controller.points);
    await t.drag(pad, const Offset(-50, 30));
    await t.pump();
    expect(controller.points.length, greaterThan(first.length));

    await t.tap(find.text('Undo'));
    await t.pump();
    expect(controller.points.length, first.length);

    await t.tap(find.text('Undo'));
    await t.pump();
    expect(controller.isEmpty, isTrue);
    expect(find.text('Sign here'), findsOneWidget);
  });

  test('Undo keeps a signature restored from a draft', () {
    // Restored points carry no undo history; the package's own undo() would
    // wipe them along with the new stroke.
    Point p(double x, PointType type) => Point(Offset(x, 10), type, 1);
    controller.points = [
      p(1, PointType.tap),
      p(2, PointType.move),
      p(3, PointType.tap),
    ];
    controller.points = [
      ...controller.points,
      p(10, PointType.tap),
      p(11, PointType.move),
      p(12, PointType.tap),
    ];
    undoLastStroke(controller);
    expect(controller.points.map((e) => e.offset.dx), [1, 2, 3]);
  });

  // D6: a stroke drawn at the bottom of the pad ran over the date stamp.
  testWidgets('the date stamp sits below the drawing area', (t) async {
    await pump(t);
    final stamp = find.textContaining('15 Nov 2026');
    expect(stamp, findsOneWidget);
    expect(t.getRect(stamp).top, greaterThanOrEqualTo(t.getRect(pad).bottom));
  });

  // D8: the stamp keeps time by itself, so the screen need not rebuild.
  testWidgets('the stamp ticks on its own', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SignatureBoard(controller: controller, onCleared: () {}),
        ),
      ),
    );
    final stamp = find.descendant(
      of: find.byKey(const Key('signature-stamp')),
      matching: find.byType(Text),
    );
    final before = t.widget(stamp);
    await t.pump(const Duration(seconds: 1));
    expect(identical(before, t.widget(stamp)), isFalse);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
