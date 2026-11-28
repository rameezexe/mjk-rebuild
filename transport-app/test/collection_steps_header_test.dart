import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mjk_transport/widgets/collection_steps.dart';

// C1: the step header must stay compact so the first box shows without
// scrolling -- bar first, then "Step n of m", then a short title and the hint.
void main() {
  // A 360 px wide phone, in a ListView as the collection screens use it.
  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(360, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: const [
              CollectionSteps(
                current: 3,
                labels: collectionStepLabels,
                title: 'Participants details',
                subtitle:
                    'Enter the participant’s details and programme registration.',
              ),
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('progress bar sits above a plain "Step n of m" and the title', (
    t,
  ) async {
    await pump(t);
    final step = find.text('Step 4 of 6');
    expect(step, findsOneWidget);
    expect(find.textContaining('STEP'), findsNothing);

    final bar = find.byType(Row).first;
    final title = find.text('Participants details');
    expect(t.getTopLeft(bar).dy, lessThan(t.getTopLeft(step).dy));
    expect(t.getTopLeft(step).dy, lessThan(t.getTopLeft(title).dy));
    expect(t.widget<Text>(title).style!.fontSize, 20);
  });

  // The test font draws every glyph as a full square, so text wraps more
  // than on a phone: the old header measured 208 px here, this one 142.
  // The NGO's "Participants details" (Dec 2026) wraps one more line under
  // the square test font (168 px); on a phone it fits on one line.
  testWidgets('header stays compact', (t) async {
    await pump(t);
    expect(t.getSize(find.byType(CollectionSteps)).height, lessThan(180));
  });

  // D4: step 5 opens with the parent contacts, not the sample.
  test('step 5 is called Contacts', () {
    expect(collectionStepLabels[4], 'Contacts');
  });
}
