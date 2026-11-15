import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/core/time_format.dart';

/// D9: one time format, 12-hour with lowercase am/pm (owner's choice).
void main() {
  final afternoon = DateTime(2026, 11, 15, 15, 45, 7);
  final morning = DateTime(2026, 3, 2, 9, 5);

  // A non-breaking space keeps "pm" with its time on a narrow line.
  String plain(String s) => s.replaceAll('\u00a0', ' ');

  test('12-hour, lowercase am/pm', () {
    expect(plain(clockTime(afternoon)), '3:45 pm');
    expect(plain(clockTime(morning)), '9:05 am');
    expect(plain(dayAndTime(afternoon)), '15 Nov, 3:45 pm');
    expect(plain(fullDateTime(morning)), '2 Mar 2026, 9:05 am');
    expect(plain(fullDateTimeSeconds(afternoon)), '15 Nov 2026, 3:45:07 pm');
  });

  test('am/pm cannot wrap away from its time, except in photo pixels', () {
    expect(clockTime(afternoon), '3:45\u00a0pm');
    expect(dayAndTime(afternoon), endsWith('3:45\u00a0pm'));
    expect(stampDateTime(afternoon), '15 Nov 2026, 3:45 pm');
  });

  test('no screen formats a time by itself', () {
    final own = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      if (f.path.endsWith('time_format.dart')) continue;
      if (f.readAsStringSync().contains('DateFormat(')) own.add(f.path);
    }
    expect(own, isEmpty, reason: 'use core/time_format.dart: $own');
  });
}
