import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mjk_transport/widgets/common.dart';

// C7: a taken box photo shows as a thumbnail, not only a tick, and can be
// checked full-screen; tapping the rest of the row still retakes.
void main() {
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );

  testWidgets('thumbnail opens the photo; the row retakes', (t) async {
    var retakes = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PhotoTile(
            label: 'Photo of the sample box',
            done: true,
            photo: png,
            onTap: () => retakes++,
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.check_circle), findsNothing);
    final thumb = find.byType(Image);
    expect(thumb, findsOneWidget);

    await t.tap(thumb);
    await t.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(retakes, 0);
    await t.tap(find.byTooltip('Close'));
    await t.pumpAndSettle();

    await t.tap(find.text('Retake'));
    expect(retakes, 1);
  });

  testWidgets('no photo yet: the camera icon, as before', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PhotoTile(label: 'Photo', done: false, onTap: () {}),
        ),
      ),
    );
    expect(find.byIcon(Icons.photo_camera_outlined), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('the hint shows until the photo is taken', (t) async {
    Future<void> pump(bool done) => t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PhotoTile(
            label: 'Photo',
            hint: 'Date, time and position are stamped onto the photo.',
            done: done,
            photo: done ? png : null,
            onTap: () {},
          ),
        ),
      ),
    );
    await pump(false);
    expect(find.textContaining('stamped onto'), findsOneWidget);
    await pump(true);
    expect(find.textContaining('stamped onto'), findsNothing);
  });
}
