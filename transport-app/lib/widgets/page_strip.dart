import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../theme.dart';

/// A document photographed page by page: a row of thumbnails, then an "add"
/// tile until [max] is reached. Tap a page to check it full-screen; the corner
/// cross removes it, unless [onRemove] is null. Used for the consent form and
/// the annexure.
class PageStrip extends StatelessWidget {
  const PageStrip({
    super.key,
    required this.pages,
    required this.max,
    required this.onAdd,
    this.onRemove,
  });

  final List<UploadFile> pages;
  final int max;
  final VoidCallback onAdd;

  /// Null once the pages can no longer be taken back — the server already
  /// holds some of them, and removing one would renumber the rest.
  final void Function(int index)? onRemove;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 92,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: pages.length + (pages.length < max ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (context, i) {
        if (i == pages.length) {
          return _AddPageTile(page: i + 1, onTap: onAdd);
        }
        return _PageThumb(
          page: i + 1,
          file: pages[i],
          onRemove: onRemove == null ? null : () => onRemove!(i),
        );
      },
    ),
  );
}

class _AddPageTile extends StatelessWidget {
  const _AddPageTile({required this.page, required this.onTap});
  final int page;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        width: 78,
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.line),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.add_a_photo_outlined,
              color: AppColors.accent,
              size: 22,
            ),
            const SizedBox(height: 6),
            Text(
              'Page $page',
              style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
            ),
          ],
        ),
      ),
    );
  }
}

class _PageThumb extends StatelessWidget {
  const _PageThumb({
    required this.page,
    required this.file,
    required this.onRemove,
  });
  final int page;
  final UploadFile file;
  final VoidCallback? onRemove;

  /// Shows the captured page full-screen so the rider can check it is readable
  /// before moving on — pinch to zoom, tap the corner to close.
  void _preview(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            InteractiveViewer(
              child: Center(
                child: Image.memory(file.bytes, fit: BoxFit.contain),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: SafeArea(
                child: Column(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white),
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black45,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    if (onRemove != null) ...[
                      const SizedBox(height: 8),
                      IconButton(
                        tooltip: 'Retake this page',
                        icon: const Icon(
                          Icons.delete_outline,
                          color: Colors.white,
                        ),
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.black45,
                        ),
                        onPressed: () {
                          Navigator.of(context).pop();
                          onRemove!();
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 24,
              child: Text(
                'Page $page',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _preview(context),
      child: SizedBox(
        width: 78,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.accent),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Image.memory(
                  file.bytes,
                  width: 78,
                  height: 92,
                  fit: BoxFit.cover,
                ),
              ),
            ),
            // Page number badge, bottom-left.
            Positioned(
              left: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '$page',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            if (onRemove != null)
              Positioned(
                top: -6,
                right: -6,
                child: IconButton(
                  tooltip: 'Remove page $page',
                  iconSize: 16,
                  onPressed: onRemove,
                  icon: const Icon(Icons.close, color: AppColors.inkSoft),
                  style: IconButton.styleFrom(
                    backgroundColor: AppColors.surface,
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(24, 24),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
