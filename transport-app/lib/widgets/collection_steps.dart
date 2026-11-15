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

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'STEP ${current + 1} OF ${labels.length} · ${labels[current].toUpperCase()}',
          style: const TextStyle(
            color: AppColors.accent,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.2,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          title,
          style: const TextStyle(
            fontFamily: 'Manrope',
            fontSize: 25,
            height: 1.25,
            fontWeight: FontWeight.w800,
            color: AppColors.ink,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          style: const TextStyle(
            color: AppColors.inkSoft,
            fontSize: 14,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 20),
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
  'Child',
  'Sample',
  'Review',
];
const repeatStepLabels = ['Pickup', 'Annexure', 'Review'];

/// A kept-alive section: controllers, dropdown state and signatures survive
/// moving Back/Continue, without the hidden section participating in layout.
class CollectionPage extends StatelessWidget {
  const CollectionPage({
    super.key,
    required this.visible,
    required this.children,
    this.formKey,
  });
  final bool visible;
  final List<Widget> children;
  final GlobalKey<FormState>? formKey;

  @override
  Widget build(BuildContext context) {
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    return Visibility(
      visible: visible,
      maintainState: true,
      child: formKey == null ? body : Form(key: formKey, child: body),
    );
  }
}
