import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:signature/signature.dart';

import '../theme.dart';

/// Black pad, white ink, with the live date and time on it -- locked until the
/// rider taps it.
///
/// The `signature` package records every finger movement on the pad as ink and
/// deliberately swallows vertical drags so the page cannot scroll while someone
/// signs. On a 190 px pad that fills much of a phone at a large font size, a
/// rider scrolling the form drew stray strokes into the signature and the page
/// never moved (A6). So the pad starts locked: a swipe across it scrolls like
/// any other part of the page, and one tap unlocks it for signing. It locks
/// again on Done or on a touch anywhere outside it.
///
/// The lock is screen state only. What is saved -- the controller's points and
/// the exported image -- is exactly what it was.
///
/// Shared by the first-visit form, the repeat visit and the lab hand-over, so
/// the pad looks and behaves the same in the rider's hand on all three.
class SignatureBoard extends StatefulWidget {
  const SignatureBoard({
    super.key,
    required this.controller,
    required this.now,
    required this.onCleared,
    this.label = 'Signature *',
  });

  final SignatureController controller;

  /// The moment shown on the pad, ticking while the screen is open.
  final DateTime now;

  /// Called after Clear, so the screen can re-check what is missing.
  final VoidCallback onCleared;

  /// Shown above the pad; null when the screen has its own heading.
  final String? label;

  @override
  State<SignatureBoard> createState() => _SignatureBoardState();
}

class _SignatureBoardState extends State<SignatureBoard> {
  bool _active = false;

  void _unlock() {
    // The keyboard may be up from the last box, covering the pad.
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _active = true);
  }

  void _lock() {
    if (_active) setState(() => _active = false);
  }

  @override
  Widget build(BuildContext context) {
    return TapRegion(
      // Anything outside the pad and its buttons -- including the start of a
      // scroll elsewhere on the page -- ends signing.
      onTapOutside: (_) => _lock(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.label case final label?) ...[
            Text(
              label,
              style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
            ),
            const SizedBox(height: 8),
          ],
          AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: _active ? AppColors.accent : Colors.transparent,
                width: 2,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                children: [
                  // Locked, the pad sees no touches at all, so a drag that
                  // starts on it reaches the page's scroll view instead.
                  IgnorePointer(
                    ignoring: !_active,
                    child: Signature(
                      controller: widget.controller,
                      height: 190,
                      backgroundColor: Colors.black,
                    ),
                  ),
                  // On the board itself, bottom left, ticking -- so the person
                  // signing can see the moment they are signing for. The
                  // exported image carries the same stamp in its pixels.
                  Positioned(
                    left: 12,
                    bottom: 10,
                    child: IgnorePointer(
                      child: Text(
                        DateFormat('d MMM yyyy, h:mm:ss a').format(widget.now),
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white70,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                  if (!_active)
                    Positioned.fill(
                      // A tap, not a drag: the scroll view still wins a swipe.
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _unlock,
                        child: ListenableBuilder(
                          listenable: widget.controller,
                          builder: (context, _) => widget.controller.isEmpty
                              ? const Center(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.draw_outlined,
                                        color: Colors.white70,
                                      ),
                                      SizedBox(width: 8),
                                      Flexible(
                                        child: Text(
                                          'Tap here to sign',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 16,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : const SizedBox.expand(),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  _active
                      ? 'Signing… press Done when finished.'
                      : widget.controller.isNotEmpty
                      ? 'Tap the pad to add to the signature.'
                      : '',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.inkSoft,
                  ),
                ),
              ),
              TextButton(
                onPressed: () {
                  widget.controller.clear();
                  widget.onCleared();
                  setState(() {});
                },
                child: const Text('Clear'),
              ),
              if (_active)
                FilledButton(
                  onPressed: _lock,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(88, 42),
                  ),
                  child: const Text('Done'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
