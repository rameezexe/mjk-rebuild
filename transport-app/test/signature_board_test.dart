import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/theme.dart';
import 'package:mjk_transport/widgets/signature_board.dart';
import 'package:signature/signature.dart';

/// A6: a swipe over the pad used to draw a stroke and leave the page still.
void main() {
  late SignatureController controller;
  late ScrollController scroll;

  setUp(() {
    controller = SignatureController(penColor: Colors.white);
    scroll = ScrollController();
  });
  tearDown(() {
    controller.dispose();
    scroll.dispose();
  });

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(390, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: ListView(
            controller: scroll,
            padding: const EdgeInsets.all(16),
            children: [
              const SizedBox(height: 300, child: Text('above')),
              SignatureBoard(
                controller: controller,
                now: DateTime(2026, 11, 15, 10),
                onCleared: () {},
              ),
              const SizedBox(height: 900, child: Text('below')),
            ],
          ),
        ),
      ),
    );
  }

  final pad = find.byType(Signature);

  testWidgets('a swipe over the locked pad scrolls and draws nothing', (
    t,
  ) async {
    await pump(t);
    expect(find.text('Tap here to sign'), findsOneWidget);
    await t.drag(pad, const Offset(0, -150));
    await t.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
    expect(controller.isEmpty, isTrue);
  });

  testWidgets('tap unlocks, a stroke draws, Done locks again', (t) async {
    await pump(t);
    await t.tap(pad);
    await t.pump();
    expect(find.text('Done'), findsOneWidget);
    expect(find.text('Tap here to sign'), findsNothing);

    final before = scroll.offset;
    await t.drag(pad, const Offset(60, 40));
    await t.pump();
    expect(controller.isNotEmpty, isTrue);
    expect(scroll.offset, before, reason: 'signing must not scroll the page');

    await t.tap(find.text('Done'));
    await t.pump();
    expect(find.text('Done'), findsNothing);
    final points = controller.points.length;
    await t.drag(pad, const Offset(0, -100));
    await t.pumpAndSettle();
    expect(controller.points.length, points, reason: 'locked again');
  });

  testWidgets('a touch outside the pad locks it', (t) async {
    await pump(t);
    await t.tap(pad);
    await t.pump();
    expect(find.text('Done'), findsOneWidget);
    await t.tap(find.text('above'));
    await t.pump();
    expect(find.text('Done'), findsNothing);
  });
}
