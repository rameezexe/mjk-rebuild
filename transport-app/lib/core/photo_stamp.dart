import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';

/// Burns the date, time and position into the bottom-left of a photo.
///
/// The stamp is drawn into the pixels, not stored beside them: EXIF is trivial
/// to strip or edit, and the point of these photos is that someone reviewing a
/// run months later can see when and where the box was actually photographed
/// without having to trust the file it arrived in.
///
/// Bottom-left because the subject — a thermometer display, a form — is
/// centred, and a courier holding a phone one-handed tends to tilt the frame
/// down and right.
class PhotoStamp {
  PhotoStamp._();

  /// Returns re-encoded JPEG bytes with the caption drawn on.
  ///
  /// Never throws: an unstampable photo is still evidence, so on any failure
  /// the original bytes come back unchanged rather than the capture being lost.
  static Uint8List apply(
    Uint8List bytes, {
    required DateTime at,
    double? latitude,
    double? longitude,
    double? accuracyM,
    String? place,
  }) {
    try {
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return bytes;

      final lines = <String>[
        DateFormat('d MMM yyyy, h:mm a').format(at),
        if (latitude != null && longitude != null)
          '${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}'
              '${accuracyM != null ? '  ±${accuracyM.round()} m' : ''}',
        if (place != null && place.trim().isNotEmpty) place.trim(),
      ];

      // Scale with the image so the stamp is legible on a 1600px photo and not
      // absurd on a small one.
      final scale = (decoded.width / 640).clamp(1.0, 4.0);
      final font = scale >= 2.4 ? img.arial48 : img.arial24;
      final pad = (10 * scale).round();
      final lineHeight = font.lineHeight;
      final boxHeight = lineHeight * lines.length + pad;

      // A translucent band, so the caption stays readable over a bright dial or
      // a dark bag without knowing anything about the photo underneath.
      img.fillRect(
        decoded,
        x1: 0,
        y1: decoded.height - boxHeight,
        x2: decoded.width,
        y2: decoded.height,
        color: img.ColorRgba8(0, 0, 0, 140),
      );

      var y = decoded.height - boxHeight + (pad ~/ 2);
      for (final line in lines) {
        img.drawString(decoded, line,
            font: font, x: pad, y: y, color: img.ColorRgb8(255, 255, 255));
        y += lineHeight;
      }

      return Uint8List.fromList(img.encodeJpg(decoded, quality: 85));
    } catch (_) {
      return bytes;
    }
  }
}
