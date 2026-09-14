import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../theme.dart';

/// Straighten and trim a photo before it is stamped and uploaded.
///
/// Deliberately written in Dart rather than reaching for image_cropper. That
/// plugin needs its own activity in the manifest and an AppCompat theme, and
/// without both it throws on launch and takes the process down — couriers
/// reported it as "the app closes when I photograph the box". Nothing here
/// touches the platform, so that failure cannot come back.
///
/// Runs on the raw capture, *before* [PhotoStamp] burns the caption in:
/// rotating a stamped photo would stand the date and coordinates on their side.
class PhotoEditScreen extends StatefulWidget {
  const PhotoEditScreen({super.key, required this.bytes, required this.title});

  final Uint8List bytes;
  final String title;

  /// Opens the editor over [context]. Returns the edited JPEG, or null if the
  /// courier backed out — callers treat that exactly like backing out of the
  /// camera, so the photo is discarded and the tile stays empty.
  static Future<Uint8List?> open(
    BuildContext context,
    Uint8List bytes,
    String title,
  ) {
    return Navigator.of(context).push<Uint8List>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => PhotoEditScreen(bytes: bytes, title: title),
      ),
    );
  }

  @override
  State<PhotoEditScreen> createState() => _PhotoEditScreenState();
}

/// The corner being dragged, or the whole window being moved.
enum _Grip { none, topLeft, topRight, bottomLeft, bottomRight, move }

class _PhotoEditScreenState extends State<PhotoEditScreen> {
  /// A crop window smaller than this is almost certainly a stray fingertip.
  static const _minSide = 56.0;

  /// How close a finger has to land to a corner to count as grabbing it.
  static const _gripRadius = 40.0;

  img.Image? _src;
  int _turns = 0;

  /// The crop window in on-screen pixels, relative to the top-left of the
  /// displayed photo. Null until the first layout gives us a size to fill.
  Rect? _crop;
  Size _canvas = Size.zero;

  _Grip _grip = _Grip.none;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Decoding a 1600px JPEG blocks for a beat. Do it after the push animation
    // has a frame on screen so the transition does not stutter.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final decoded = img.decodeImage(widget.bytes);
      if (mounted) setState(() => _src = decoded);
    });
  }

  bool get _sideways => _turns.isOdd;

  /// The photo's dimensions as currently displayed, i.e. after rotation.
  double get _srcW =>
      (_sideways ? _src!.height : _src!.width).toDouble();
  double get _srcH =>
      (_sideways ? _src!.width : _src!.height).toDouble();

  void _rotate(int by) {
    setState(() {
      _turns = (_turns + by) % 4;
      // The frame just changed shape, so any window drawn inside the old one is
      // meaningless. Start clean rather than guess at a mapping.
      _crop = null;
    });
  }

  /// Places the crop window over the whole photo, sized to [canvas].
  void _resetCrop(Size canvas) {
    _canvas = canvas;
    _crop = Offset.zero & canvas;
  }

  bool get _isFullFrame {
    final c = _crop;
    if (c == null || _canvas == Size.zero) return true;
    return c.left <= 0.5 &&
        c.top <= 0.5 &&
        c.right >= _canvas.width - 0.5 &&
        c.bottom >= _canvas.height - 0.5;
  }

  void _onPanStart(Offset p) {
    final c = _crop;
    if (c == null) return;
    double d(Offset a) => (a - p).distance;

    var grip = _Grip.none;
    var best = _gripRadius;
    for (final entry in <_Grip, Offset>{
      _Grip.topLeft: c.topLeft,
      _Grip.topRight: c.topRight,
      _Grip.bottomLeft: c.bottomLeft,
      _Grip.bottomRight: c.bottomRight,
    }.entries) {
      final dist = d(entry.value);
      if (dist < best) {
        best = dist;
        grip = entry.key;
      }
    }
    if (grip == _Grip.none && c.contains(p)) grip = _Grip.move;
    setState(() => _grip = grip);
  }

  void _onPanUpdate(Offset delta) {
    final c = _crop;
    if (c == null || _grip == _Grip.none) return;

    final w = _canvas.width, h = _canvas.height;
    late Rect next;

    switch (_grip) {
      case _Grip.move:
        final dx = delta.dx.clamp(-c.left, w - c.right);
        final dy = delta.dy.clamp(-c.top, h - c.bottom);
        next = c.shift(Offset(dx, dy));
      case _Grip.topLeft:
        next = Rect.fromLTRB(
          (c.left + delta.dx).clamp(0.0, c.right - _minSide),
          (c.top + delta.dy).clamp(0.0, c.bottom - _minSide),
          c.right,
          c.bottom,
        );
      case _Grip.topRight:
        next = Rect.fromLTRB(
          c.left,
          (c.top + delta.dy).clamp(0.0, c.bottom - _minSide),
          (c.right + delta.dx).clamp(c.left + _minSide, w),
          c.bottom,
        );
      case _Grip.bottomLeft:
        next = Rect.fromLTRB(
          (c.left + delta.dx).clamp(0.0, c.right - _minSide),
          c.top,
          c.right,
          (c.bottom + delta.dy).clamp(c.top + _minSide, h),
        );
      case _Grip.bottomRight:
        next = Rect.fromLTRB(
          c.left,
          c.top,
          (c.right + delta.dx).clamp(c.left + _minSide, w),
          (c.bottom + delta.dy).clamp(c.top + _minSide, h),
        );
      case _Grip.none:
        return;
    }
    setState(() => _crop = next);
  }

  Future<void> _confirm() async {
    final src = _src;
    if (src == null) return;

    // Nothing was changed. Hand back the original bytes instead of re-encoding
    // them — a pointless JPEG round-trip only costs quality.
    if (_turns == 0 && _isFullFrame) {
      Navigator.of(context).pop(widget.bytes);
      return;
    }

    setState(() => _busy = true);
    // Let the spinner reach the screen before the synchronous pixel work.
    await Future<void>.delayed(Duration.zero);

    Uint8List out;
    try {
      var edited = _turns == 0 ? src : img.copyRotate(src, angle: _turns * 90);
      final c = _crop;
      if (c != null && !_isFullFrame) {
        // On-screen pixels back to image pixels. The displayed photo is the
        // rotated one, so `edited` and `_canvas` already share an orientation.
        final sx = edited.width / _canvas.width;
        final sy = edited.height / _canvas.height;
        final x = (c.left * sx).round().clamp(0, edited.width - 1);
        final y = (c.top * sy).round().clamp(0, edited.height - 1);
        edited = img.copyCrop(
          edited,
          x: x,
          y: y,
          width: (c.width * sx).round().clamp(1, edited.width - x),
          height: (c.height * sy).round().clamp(1, edited.height - y),
        );
      }
      out = Uint8List.fromList(img.encodeJpg(edited, quality: 88));
    } catch (_) {
      // An unexpected decode/encode failure must not cost the courier a photo
      // they have already taken. Keep the original.
      out = widget.bytes;
    }

    if (!mounted) return;
    Navigator.of(context).pop(out);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(widget.title),
        backgroundColor: Colors.black,
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: 'Discard and retake',
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _ToolButton(
                    icon: Icons.rotate_90_degrees_ccw_outlined,
                    label: 'Rotate left',
                    onPressed: _busy || _src == null ? null : () => _rotate(3),
                  ),
                  const SizedBox(width: 12),
                  _ToolButton(
                    icon: Icons.rotate_90_degrees_cw_outlined,
                    label: 'Rotate right',
                    onPressed: _busy || _src == null ? null : () => _rotate(1),
                  ),
                  const SizedBox(width: 12),
                  _ToolButton(
                    icon: Icons.crop_free,
                    label: 'Reset crop',
                    onPressed: _busy || _src == null || _isFullFrame
                        ? null
                        : () => setState(() => _resetCrop(_canvas)),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _busy || _src == null ? null : _confirm,
                child: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Use photo'),
              ),
            ],
          ),
        ),
      ),
      body: _src == null
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.accent))
          : Padding(
              padding: const EdgeInsets.all(16),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // Fit the photo inside the available space, preserving its
                  // aspect ratio — the same maths BoxFit.contain would do, but
                  // we need the numbers to position the crop window over it.
                  final scale = math.min(
                    constraints.maxWidth / _srcW,
                    constraints.maxHeight / _srcH,
                  );
                  final size = Size(_srcW * scale, _srcH * scale);

                  if (_crop == null || _canvas != size) {
                    // Layout changed under us (first build, rotation, keyboard).
                    // Scheduled, because build must not call setState.
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) setState(() => _resetCrop(size));
                    });
                  }

                  return Center(
                    child: SizedBox(
                      width: size.width,
                      height: size.height,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: RotatedBox(
                              quarterTurns: _turns,
                              child: Image.memory(widget.bytes,
                                  fit: BoxFit.fill, gaplessPlayback: true),
                            ),
                          ),
                          if (_crop != null && _canvas == size)
                            Positioned.fill(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onPanStart: (d) => _onPanStart(d.localPosition),
                                onPanUpdate: (d) => _onPanUpdate(d.delta),
                                onPanEnd: (_) =>
                                    setState(() => _grip = _Grip.none),
                                child: CustomPaint(
                                  painter: _CropPainter(_crop!),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}

/// Dims everything outside the crop window and marks the four corners.
class _CropPainter extends CustomPainter {
  const _CropPainter(this.crop);

  final Rect crop;

  @override
  void paint(Canvas canvas, Size size) {
    final shade = Paint()..color = Colors.black.withValues(alpha: 0.55);
    // Four bands around the window, rather than a path with a hole — cheaper,
    // and it never leaves a seam on fractional pixel boundaries.
    canvas.drawRect(Rect.fromLTRB(0, 0, size.width, crop.top), shade);
    canvas.drawRect(
        Rect.fromLTRB(0, crop.bottom, size.width, size.height), shade);
    canvas.drawRect(Rect.fromLTRB(0, crop.top, crop.left, crop.bottom), shade);
    canvas.drawRect(
        Rect.fromLTRB(crop.right, crop.top, size.width, crop.bottom), shade);

    final hairline = Paint()
      ..color = Colors.white.withValues(alpha: 0.55)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    canvas.drawRect(crop, hairline);

    // Thirds, the standard framing guide.
    final guide = Paint()
      ..color = Colors.white.withValues(alpha: 0.25)
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      final x = crop.left + crop.width * i / 3;
      final y = crop.top + crop.height * i / 3;
      canvas.drawLine(Offset(x, crop.top), Offset(x, crop.bottom), guide);
      canvas.drawLine(Offset(crop.left, y), Offset(crop.right, y), guide);
    }

    // Corner brackets — the visible target for a thumb.
    final corner = Paint()
      ..color = Colors.white
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    const arm = 22.0;
    void bracket(Offset at, double dx, double dy) {
      canvas.drawLine(at, at.translate(arm * dx, 0), corner);
      canvas.drawLine(at, at.translate(0, arm * dy), corner);
    }

    bracket(crop.topLeft, 1, 1);
    bracket(crop.topRight, -1, 1);
    bracket(crop.bottomLeft, 1, -1);
    bracket(crop.bottomRight, -1, -1);
  }

  @override
  bool shouldRepaint(_CropPainter old) => old.crop != crop;
}

/// An icon over a caption, sized for a thumb on a dark toolbar.
class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final colour = enabled ? Colors.white : Colors.white38;

    return Expanded(
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            children: [
              Icon(icon, color: colour, size: 26),
              const SizedBox(height: 6),
              Text(label,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: colour)),
            ],
          ),
        ),
      ),
    );
  }
}
