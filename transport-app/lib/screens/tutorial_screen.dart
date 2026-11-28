import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../theme.dart';

/// One card of the "How it works" guide.
class TutorialCard {
  const TutorialCard(this.title, this.body, this.image);
  final String title;
  final String body;

  /// A real screen from the app, taken with TST test data only.
  final String image;
}

const tutorialCards = [
  TutorialCard(
    'Welcome',
    'You carry samples from the patient to the lab. Every sample is scanned, '
        'so nothing is lost on the way.',
    'assets/tutorial/1-welcome.webp',
  ),
  TutorialCard(
    'Scan the samples',
    'Tap Collect Sample. Scan every sample for one patient, keeping each label '
        'inside the white frame, then Continue.',
    'assets/tutorial/2-scan.webp',
  ),
  TutorialCard(
    'Pick up and cold chain',
    'Step 1: say where you collected it, and photograph the sample box.',
    'assets/tutorial/3-pickup.webp',
  ),
  TutorialCard(
    'Consent and annexure',
    'Steps 2 and 3: who took consent. Photograph every annexure page, '
        'starting with the page that has the QR sticker.',
    'assets/tutorial/4-annexure.webp',
  ),
  TutorialCard(
    'Participant, contacts and lab',
    "Steps 4 and 5: the participant's details, at least one parent's mobile, and "
        'the IRL lab.',
    'assets/tutorial/5-child.webp',
  ),
  TutorialCard(
    'Check and sign',
    'Step 6: check the summary. The parent signs on the black pad, then tap '
        'Save sample.',
    'assets/tutorial/6-sign.webp',
  ),
  TutorialCard(
    'Submission to lab',
    'Tap Submit Sample to Lab. Pick the lab, tick the patients, and the lab '
        'technician signs.',
    'assets/tutorial/7-handover.webp',
  ),
  TutorialCard(
    'Good to know',
    'Finish later keeps your work on this phone. No signal? You can still '
        'scan and fill everything in — tap Save again once you have signal. '
        '"Collected, not at lab" shows what you still carry.',
    'assets/tutorial/8-bag.webp',
  ),
];

const _seenKey = 'mjk.tutorialSeen';
const _store = FlutterSecureStorage();

/// Opens the guide the first time anyone signs in on this phone. Kept per
/// phone, not per account: sign-out does not clear it.
Future<void> showTutorialIfFirstTime(BuildContext context) async {
  final seen = await _store.read(key: _seenKey).catchError((_) => null);
  if (seen != null || !context.mounted) return;
  await _store.write(key: _seenKey, value: '1').catchError((_) {});
  if (!context.mounted) return;
  await openTutorial(context);
}

Future<void> openTutorial(BuildContext context) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => const TutorialScreen()));

/// "How it works": swipe or tap Next through the cards; Skip leaves at once.
class TutorialScreen extends StatefulWidget {
  const TutorialScreen({super.key});

  @override
  State<TutorialScreen> createState() => _TutorialScreenState();
}

class _TutorialScreenState extends State<TutorialScreen> {
  final _pages = PageController();
  int _index = 0;

  bool get _last => _index == tutorialCards.length - 1;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _next() {
    if (_last) {
      Navigator.of(context).pop();
      return;
    }
    _pages.nextPage(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('How it works'),
        automaticallyImplyLeading: false,
        actions: [
          if (!_last)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              child: const Text('Skip'),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: PageView.builder(
                controller: _pages,
                itemCount: tutorialCards.length,
                onPageChanged: (i) => setState(() => _index = i),
                itemBuilder: (_, i) => _CardView(tutorialCards[i]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Semantics(
                label: 'Card ${_index + 1} of ${tutorialCards.length}',
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < tutorialCards.length; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: i == _index ? 18 : 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: i == _index
                              ? AppColors.accent
                              : AppColors.line,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: FilledButton(
                onPressed: _next,
                child: Text(_last ? 'Done' : 'Next'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CardView extends StatelessWidget {
  const _CardView(this.card);
  final TutorialCard card;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // A phone screen inside the page: framed so it does not read as
          // the real, tappable screen.
          Center(
            child: Container(
              constraints: const BoxConstraints(maxHeight: 380),
              decoration: BoxDecoration(
                border: Border.all(color: AppColors.line, width: 6),
                borderRadius: BorderRadius.circular(22),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.asset(
                  card.image,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const SizedBox(
                    width: 180,
                    height: 380,
                    child: ColoredBox(color: AppColors.muted),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 22),
          Text(
            card.title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: 'Manrope',
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            card.body,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 16,
              height: 1.45,
              color: AppColors.inkSoft,
            ),
          ),
        ],
      ),
    );
  }
}
