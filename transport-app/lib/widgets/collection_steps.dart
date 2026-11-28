import 'package:flutter/material.dart';

import '../theme.dart';

/// Progress follows the existing collection screens; it never changes the
/// transport stages sent to the server.
class CollectionSteps extends StatelessWidget {
  const CollectionSteps({
    super.key,
    required this.current,
    required this.labels,
    required this.title,
    required this.subtitle,
  });

  final int current;
  final List<String> labels;
  final String title;
  final String subtitle;

  // Kept compact so the first box shows without scrolling (C1): the bar,
  // a small "Step n of m", a short plain title, then the hint. Titles fit
  // one line at normal font size; they may wrap, never truncate, at large.
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          label: 'Step ${current + 1} of ${labels.length}: ${labels[current]}',
          child: Row(
            children: List.generate(
              labels.length,
              (i) => Expanded(
                child: Container(
                  height: 5,
                  margin: EdgeInsets.only(
                    right: i == labels.length - 1 ? 0 : 5,
                  ),
                  decoration: BoxDecoration(
                    color: i <= current ? AppColors.accent : AppColors.line,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        ExcludeSemantics(
          child: Text(
            'Step ${current + 1} of ${labels.length}',
            style: const TextStyle(
              color: AppColors.accent,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          title,
          style: const TextStyle(
            fontFamily: 'Manrope',
            fontSize: 20,
            height: 1.3,
            fontWeight: FontWeight.w800,
            color: AppColors.ink,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          style: const TextStyle(
            color: AppColors.inkSoft,
            fontSize: 14,
            height: 1.4,
          ),
        ),
      ],
    ),
  );
}

/// `scrollPadding` for every text box in the collection and hand-over forms.
///
/// Flutter's default keeps only 20 px clear below a focused box, so the box
/// after it sat under the keyboard -- after the father's name, a sliver of
/// "Father mobile" showed (A5). 160 px fits the next box and its label at a
/// large phone font size.
const fieldScrollPadding = EdgeInsets.fromLTRB(20, 20, 20, 160);

const collectionStepLabels = [
  'Pickup',
  'Consent',
  'Annexure',
  'Participant',
  'Contacts',
  'Review',
];
const repeatStepLabels = ['Pickup', 'Annexure', 'Review'];

/// The top-bar action that leaves a first-visit collection for later (C3).
///
/// The draft is already on the phone; this just says so and goes home, where
/// the Resume card reopens it at the same step. White, like "Mark all": the
/// theme's teal text would vanish on the teal bar (A3).
class FinishLaterButton extends StatelessWidget {
  const FinishLaterButton({super.key, required this.onPressed});
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: Colors.white,
      textStyle: const TextStyle(
        fontFamily: 'DMSans',
        fontSize: 15,
        fontWeight: FontWeight.w700,
      ),
    ),
    child: const Text('Finish later'),
  );
}

const finishLaterNote = 'Kept on this phone. Resume it from here.';

/// Which step on the collection screen Review asked to change (C3).
enum CollectEdit { pickup, consent }

/// Hand-over to the lab: check-in, choose samples, submission (C2).
const handOverStepLabels = ['Lab', 'Samples', 'Submit'];

/// A kept-alive section: controllers, dropdown state and signatures survive
/// moving Back/Continue, without the hidden section participating in layout.
class CollectionPage extends StatelessWidget {
  const CollectionPage({
    super.key,
    required this.visible,
    required this.children,
    this.formKey,
    this.checked = false,
  });
  final bool visible;
  final List<Widget> children;
  final GlobalKey<FormState>? formKey;

  /// Set once Continue has found a problem on this step. From then on each
  /// box re-checks as it is edited, so a fixed name loses its "cannot contain
  /// numbers" at once instead of keeping it until the next Continue. Before
  /// that nothing is checked while typing: a half-typed mobile is not wrong.
  final bool checked;

  @override
  Widget build(BuildContext context) {
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    return Visibility(
      visible: visible,
      maintainState: true,
      child: formKey == null
          ? body
          : Form(
              key: formKey,
              autovalidateMode: checked
                  ? AutovalidateMode.onUserInteraction
                  : AutovalidateMode.disabled,
              child: body,
            ),
    );
  }
}
