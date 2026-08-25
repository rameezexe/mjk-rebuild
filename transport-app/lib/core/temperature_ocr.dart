import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

/// Best-effort reading of a temperature off a photo of the box display.
///
/// **This will often find nothing, and that is the designed behaviour.** The
/// cold-chain loggers the couriers photograph use seven-segment digits, and
/// on-device text recognition is built for letterforms — a segmented `4` is
/// frequently read as `Ч`, `H`, or nothing at all. So:
///
///  * a confident read pre-fills the field, saving a tap;
///  * anything doubtful leaves the field **blank** rather than wrong.
///
/// A blank field costs the courier five seconds. A wrong temperature silently
/// attached to a TB specimen is a cold-chain record that lies, which is worse
/// than having no record at all. The field stays editable either way — the NGO
/// asked for that, and they were right to.
class TemperatureOcr {
  TemperatureOcr._();

  /// Sample boxes run cold but not frozen; anything outside this is a misread
  /// rather than a reading, most often a date or a serial number on the case.
  static const _minC = -30.0;
  static const _maxC = 60.0;

  /// Matches "4.2", "-3,5", "12.8 °C", "28C". Comma is a decimal separator on
  /// plenty of devices sold here.
  static final _pattern = RegExp(r'(-?\d{1,2})\s*[.,]\s*(\d)|(-?\d{1,2})\s*°?\s*C',
      caseSensitive: false);

  /// The temperature in °C, or null when nothing trustworthy was found.
  static Future<double?> read(String imagePath) async {
    if (kIsWeb) return null;
    TextRecognizer? recognizer;
    try {
      recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      final result = await recognizer.processImage(
        InputImage.fromFile(File(imagePath)),
      );

      final candidates = <double>[];
      for (final block in result.blocks) {
        for (final line in block.lines) {
          for (final m in _pattern.allMatches(line.text)) {
            final whole = m.group(1) ?? m.group(3);
            if (whole == null) continue;
            final fraction = m.group(2);
            final value = double.tryParse(
              fraction == null ? whole : '$whole.$fraction',
            );
            if (value == null || value < _minC || value > _maxC) continue;
            candidates.add(value);
          }
        }
      }

      // More than one plausible number on the display — a set point beside a
      // reading, a min/max pair — and there is no way to tell which is the one
      // being claimed. Refuse rather than guess.
      if (candidates.length != 1) {
        debugPrint('Temperature OCR: ${candidates.length} candidates, '
            'leaving the field blank');
        return null;
      }
      return candidates.first;
    } catch (e) {
      debugPrint('Temperature OCR failed: $e');
      return null;
    } finally {
      await recognizer?.close();
    }
  }
}
