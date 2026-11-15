import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// D7: much of the app was 11-12 px, small on a courier's phone in daylight.
/// Body text is now at least 13 px. Only labels stay smaller, and each file
/// may keep exactly these many:
const allowedSmall = {
  'lib/theme.dart': 1, // bottom navigation labels
  'lib/widgets/common.dart': 3, // status pill, section header, section note
  'lib/widgets/page_strip.dart': 1, // page number badge on a thumbnail
  'lib/screens/scan_screen.dart': 1, // capitals kicker above the scan title
};

void main() {
  test('no body text below 13 px (D7)', () {
    final small = RegExp(r'fontSize:\s*(\d+(?:\.\d+)?)');
    final found = <String, List<String>>{};
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        for (final m in small.allMatches(lines[i])) {
          if (double.parse(m.group(1)!) < 13) {
            (found[f.path] ??= []).add('${f.path}:${i + 1}');
          }
        }
      }
    }
    final over = <String>[
      for (final e in found.entries)
        if (e.value.length > (allowedSmall[e.key] ?? 0)) ...e.value,
    ];
    expect(over, isEmpty, reason: 'text below 13 px: $over');
  });

  // D4: the NGO's name is "MJK NGO" everywhere; the review summary missed it.
  test('no "MJK Ngo" left in the app', () {
    final left = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File && f.readAsStringSync().contains('MJK Ngo')) f.path,
    ];
    expect(left, isEmpty);
  });
}
