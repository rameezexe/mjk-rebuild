import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:signature/signature.dart';

import '../theme.dart';

/// Black pad, white ink, with the live date and time on it.
///
/// The `signature` package records every finger movement on the pad as ink and
/// swallows vertical drags so the page cannot scroll while someone signs. A
/// rider scrolling with a finger that started on the pad therefore drew a
/// stray stroke (A6). Locking the pad until tapped was tried and rejected by
/// the owner: no extra step before signing. Instead Undo removes just the
/// last stroke, where the only way out used to be Clear and a fresh signature.
///
/// Shared by the first-visit form, the repeat visit and the lab hand-over, so
/// the pad looks and behaves the same in the rider's hand on all three.
class SignatureBoard extends StatelessWidget {
  const SignatureBoard({
    super.key,
    required this.controller,
    this.now,
    required this.onCleared,
    this.label = 'Signature *',
  });

  final SignatureController controller;

  /// A fixed moment to show on the pad, for tests. Left null, the pad shows
  /// the time now and ticks each second. The tick lives in the stamp alone:
  /// a timer in the screen redrew the whole form every second (D8).
  final DateTime? now;

  /// Called after Clear or Undo, so the screen can re-check what is missing.
  final VoidCallback onCleared;

  /// Shown above the pad; null when the screen has its own heading.
  final String? label;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (label case final label?) ...[
          Text(
            label,
            style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
          ),
          const SizedBox(height: 8),
        ],
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: ColoredBox(
            color: Colors.black,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Stack(
                  children: [
                    Signature(
                      controller: controller,
                      height: 190,
                      backgroundColor: Colors.black,
                    ),
                    // A hint, not a button: it never takes a touch, and goes
                    // with the first stroke.
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ListenableBuilder(
                          listenable: controller,
                          builder: (context, _) => controller.isEmpty
                              ? const Center(
                                  child: Text(
                                    'Sign here',
                                    style: TextStyle(
                                      color: Colors.white54,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  ],
                ),
                // Below the drawing area, not on it: a stroke could run over
                // the stamp and hide it (D6). Still on the black board, ticking,
                // so the person signing sees the moment they sign for. The
                // uploaded image is the strokes alone.
                Padding(
                  key: const Key('signature-stamp'),
                  padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
                  child: _Stamp(fixed: now),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        ListenableBuilder(
          listenable: controller,
          builder: (context, _) => Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton.icon(
                onPressed: controller.isEmpty
                    ? null
                    : () {
                        undoLastStroke(controller);
                        onCleared();
                      },
                icon: const Icon(Icons.undo, size: 18),
                label: const Text('Undo'),
              ),
              TextButton(
                onPressed: controller.isEmpty
                    ? null
                    : () {
                        controller.clear();
                        onCleared();
                      },
                child: const Text('Clear'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The date and time on the board, ticking each second unless [fixed].
class _Stamp extends StatefulWidget {
  const _Stamp({this.fixed});

  final DateTime? fixed;

  @override
  State<_Stamp> createState() => _StampState();
}

class _StampState extends State<_Stamp> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    if (widget.fixed == null) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    DateFormat('d MMM yyyy, h:mm:ss a').format(widget.fixed ?? DateTime.now()),
    style: const TextStyle(
      fontSize: 13,
      color: Colors.white70,
      fontFeatures: [FontFeature.tabularFigures()],
    ),
  );
}

/// Removes the last stroke from [controller], keeping every stroke before it.
///
/// Not the package's `undo()`: that replays snapshots it took itself, so on a
/// signature restored from a draft its first undo wiped the restored strokes
/// along with the new one. This reads the strokes off the points instead. The
/// package writes each stroke as a `tap` point at finger-down, `move` points,
/// and a `tap` point at finger-up.
void undoLastStroke(SignatureController controller) {
  final points = controller.points;
  var start = 0;
  var lastStart = 0;
  while (start < points.length) {
    lastStart = start;
    var end = start + 1;
    while (end < points.length && points[end].type != PointType.tap) {
      end++;
    }
    // `end` is the finger-up tap (or past the end of a stroke cut short).
    start = end + 1;
  }
  controller.points = points.sublist(0, lastStart);
}
