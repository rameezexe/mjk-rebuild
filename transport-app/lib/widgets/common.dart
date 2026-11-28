import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../theme.dart';

/// The MJK logo on a white tile, in its own (landscape) shape: on the home
/// bar and on the sign-in screen (C14, D3). [height] is the logo's height;
/// the tile adds a small margin around it. [outlined] draws a hairline for
/// light backgrounds, where a white tile would otherwise vanish.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.height = 30, this.outlined = false});

  final double height;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: height * 0.2, vertical: height * 0.1),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(height * 0.27),
        border: outlined ? Border.all(color: AppColors.line) : null,
      ),
      child: Image.asset('assets/images/logo.png', height: height),
    );
  }
}

/// Small pill used for statuses and counts.
class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {super.key, this.tone = ChipTone.neutral, this.icon});

  final String label;
  final ChipTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      ChipTone.ok => (AppColors.okSoft, AppColors.ok),
      ChipTone.warn => (AppColors.warnSoft, AppColors.warn),
      ChipTone.danger => (AppColors.dangerSoft, AppColors.danger),
      ChipTone.accent => (AppColors.accentSoft, AppColors.accent),
      ChipTone.neutral => (AppColors.muted, AppColors.inkSoft),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: fg),
            const SizedBox(width: 4),
          ],
          // Nikshay status strings are long ("Contact Tracing form Not
          // Updated") — let the label shrink instead of overflowing the card.
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum ChipTone { neutral, ok, warn, danger, accent }

/// Nikshay follow-up fields are free text; "Not Updated" is the pending marker.
class FollowUpChip extends StatelessWidget {
  const FollowUpChip(this.value, {super.key});

  final String? value;

  @override
  Widget build(BuildContext context) {
    if (value == null || value!.isEmpty) {
      return const Text('—', style: TextStyle(color: AppColors.inkFaint));
    }
    final pending = value!.toLowerCase().contains('not updated');
    return Flexible(
      child: StatusPill(
        value!,
        tone: pending ? ChipTone.warn : ChipTone.ok,
        icon: pending ? Icons.error_outline : Icons.check_circle_outline,
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.hint,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? hint;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: AppColors.inkFaint),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.ink,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (hint != null) ...[
              const SizedBox(height: 6),
              Text(
                hint!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.inkSoft, fontSize: 14),
              ),
            ],
            if (action != null) const SizedBox(height: 16),
            ?action,
          ],
        ),
      ),
    );
  }
}

/// Puts a failure in front of the courier instead of under their thumb.
///
/// An [ErrorNote] at the bottom of a long scrolling form is easy to miss — the
/// NGO reported riders tapping "Save" over and over without seeing why nothing
/// happened. A dialog has to be dismissed, so it cannot go unread.
///
/// For a screen that failed to *load* there is nothing behind the dialog to
/// look at; those keep the inline [ErrorNote] with its Try again button.
Future<void> showErrorDialog(BuildContext context, String message) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.error_outline, color: AppColors.danger, size: 32),
      title: const Text("That didn't go through"),
      content: Text(message, textAlign: TextAlign.center),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

/// Something the rider still has to fill in before moving on.
///
/// Kept apart from [showErrorDialog]: "That didn't go through" reads as a
/// network failure, and a missing field is not one.
Future<void> showMissingDialog(BuildContext context, String message) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.edit_note, color: AppColors.accent, size: 32),
      title: const Text('One thing missing'),
      content: Text(message, textAlign: TextAlign.center),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

/// The full stop at the end of a collection. Dismissed before the app moves on,
/// so the courier knows the sample is recorded and not still in their hands.
///
/// [title] says what happened ("Sample saved"), not just "Thank you" (B5).
Future<void> showThankYouDialog(
    BuildContext context, String title, String message) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.check_circle_outline, color: AppColors.ok, size: 36),
      title: Text(title, textAlign: TextAlign.center),
      content: Text(message, textAlign: TextAlign.center),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Done'),
        ),
      ],
    ),
  );
}

/// Stands between a half-finished collection and the way out of it.
///
/// Returns true if the rider meant to leave. Dismissing the dialog by tapping
/// outside it returns false, because the safe answer to an ambiguous tap here
/// is to stay on the screen.
///
/// "Keep editing" is the filled button and leaving is the plain one, inverting
/// the usual emphasis on purpose: the two outcomes are not symmetric. Staying
/// costs a tap, while leaving costs a re-collection from a child.
Future<bool> showDiscardDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String discardLabel,
  String keepLabel = 'Keep editing',
}) async {
  final leave = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.warning_amber_rounded,
          color: AppColors.warn, size: 32),
      title: Text(title),
      content: Text(message, textAlign: TextAlign.center),
      // Stacked full width, as on the scan screen: the theme's full-width
      // FilledButton otherwise pushes the discard choice into a small link.
      // Leaving is outlined in red so it reads as the destructive choice.
      actions: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(keepLabel),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.danger,
                side: const BorderSide(color: AppColors.danger, width: 1.5),
                minimumSize: const Size.fromHeight(54),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                textStyle: const TextStyle(
                  fontFamily: 'DMSans',
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(discardLabel, textAlign: TextAlign.center),
            ),
          ],
        ),
      ],
    ),
  );
  return leave ?? false;
}

/// Full-width stacked popup buttons: the main choice filled on top, the other
/// outlined below it (C2). Same shape as [showDiscardDialog]; side by side, the
/// theme's full-width FilledButton squeezed the other choice into a small link.
class DialogButtons extends StatelessWidget {
  const DialogButtons({
    super.key,
    required this.primaryLabel,
    required this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
  });

  final String primaryLabel;
  final VoidCallback onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton(
            onPressed: onPrimary,
            child: Text(primaryLabel, textAlign: TextAlign.center),
          ),
          if (secondaryLabel != null) ...[
            const SizedBox(height: 10),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.accent,
                // The theme's hairline border vanishes against the dialog
                // surface; same as the scanner's questions.
                side: const BorderSide(color: AppColors.accent, width: 1.5),
                minimumSize: const Size.fromHeight(54),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                textStyle: const TextStyle(
                  fontFamily: 'DMSans',
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: onSecondary,
              child: Text(secondaryLabel!, textAlign: TextAlign.center),
            ),
          ],
        ],
      );
}

/// A yes/no question before something the rider vouches for. Returns true
/// only on [confirmLabel]; Cancel or a tap outside returns false.
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  IconData icon = Icons.help_outline,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(icon, color: AppColors.warn, size: 32),
      title: Text(title),
      content: Text(message, textAlign: TextAlign.center),
      actions: [
        DialogButtons(
          primaryLabel: confirmLabel,
          onPrimary: () => Navigator.of(ctx).pop(true),
          secondaryLabel: cancelLabel,
          onSecondary: () => Navigator.of(ctx).pop(false),
        ),
      ],
    ),
  );
  return ok ?? false;
}

class ErrorNote extends StatelessWidget {
  const ErrorNote(this.message, {super.key, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.dangerSoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            message,
            style: const TextStyle(color: AppColors.danger, fontSize: 14),
          ),
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.danger,
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 32),
              ),
              child: const Text('Try again'),
            ),
        ],
      ),
    );
  }
}

/// The small grey note at the end of a section header: "at least 1" for a
/// count still to be met, "2 added", "(optional)". One rule for markers (D5):
/// a required field ends in `*`, an optional one says "(optional)", and "at
/// least 1" is only for counts.
class SectionNote extends StatelessWidget {
  const SectionNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: AppColors.inkFaint,
        ),
      );
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title.toUpperCase(),
              style: const TextStyle(
                color: AppColors.inkSoft,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class PhotoTile extends StatelessWidget {
  const PhotoTile({
    super.key,
    required this.label,
    required this.done,
    required this.onTap,
    this.hint,
    this.photo,
  });

  final String label;
  final String? hint;
  final bool done;
  final VoidCallback onTap;

  /// The photo taken, shown as a thumbnail in place of the tick (C7) -- a tick
  /// said a photo existed, not that it showed the box. Tap it to check it
  /// full-screen; the rest of the row retakes.
  final Uint8List? photo;

  @override
  Widget build(BuildContext context) {
    final shot = photo;
    return Card(
      child: ListTile(
        onTap: onTap,
        leading: shot != null
            ? Semantics(
                button: true,
                label: 'Check the photo',
                child: GestureDetector(
                  onTap: () => showPhotoPreview(context, shot, label),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(
                      shot,
                      width: 48,
                      height: 48,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
              )
            : Icon(
                done ? Icons.check_circle : Icons.photo_camera_outlined,
                color: done ? AppColors.ok : AppColors.accent,
              ),
        title: Text(label, style: const TextStyle(fontSize: 14)),
        // The hint says what the photo will carry; once it is taken the row
        // only needs its label and Retake. At a large font the hint wrapped
        // to five lines beside Retake.
        subtitle: hint == null || done
            ? null
            : Text(hint!, style: const TextStyle(fontSize: 13)),
        trailing: done
            ? TextButton(onPressed: onTap, child: const Text('Retake'))
            : const Icon(Icons.chevron_right, color: AppColors.inkFaint),
      ),
    );
  }
}

/// A photo full-screen, pinch to zoom, so the rider can check it is clear.
Future<void> showPhotoPreview(
  BuildContext context,
  Uint8List bytes,
  String caption,
) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: Stack(
        children: [
          InteractiveViewer(
            child: Center(child: Image.memory(bytes, fit: BoxFit.contain)),
          ),
          Positioned(
            top: 8,
            right: 8,
            child: SafeArea(
              child: IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close, color: Colors.white),
                style: IconButton.styleFrom(backgroundColor: Colors.black45),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 24,
            child: Text(
              caption,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ),
        ],
      ),
    ),
  );
}

Future<void> showMessage(BuildContext context, String message) async {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// The old app's silhouette: a white sheet with rounded top corners tucked
/// under the blue header. Couriers recognise this shape before they read a
/// word of it, so it is worth keeping even though the contents are new.
class SheetBody extends StatelessWidget {
  const SheetBody({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: AppColors.canvas,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
    );
  }
}

/// Asks whether to photograph a page now or pick one already on the phone.
/// True for the gallery, false for the camera, null when dismissed.
///
/// Only for paperwork -- annexure and consent-form pages -- which may exist
/// only as a picture sent on WhatsApp after the paper left with the sample.
/// The box photo stays camera-only: it is evidence of this collection.
Future<bool?> askPhotoSource(BuildContext context) =>
    showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take photo'),
              onTap: () => Navigator.of(ctx).pop(false),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              subtitle: const Text('A page already on the phone'),
              onTap: () => Navigator.of(ctx).pop(true),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );

/// What a save button shows once the save has gone through, while the
/// confirmation is up, in place of a spinner that kept turning behind it (B4).
class DoneButtonLabel extends StatelessWidget {
  const DoneButtonLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.check_circle, size: 20),
          const SizedBox(width: 8),
          Text(text),
        ],
      );
}
