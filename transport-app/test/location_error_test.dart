import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/core/location.dart';

void main() {
  test('B1: a timeout reads as plain words, not the exception', () {
    final m = describeLocationError(
      TimeoutException('No location fix within 25s'),
    );
    expect(m, isNot(contains('TimeoutException')));
    expect(m, contains('Could not find your location'));
  });

  test('B1: location switched off keeps its own message', () {
    expect(
      describeLocationError(LocationDenied('Location is switched off.')),
      'Location is switched off.',
    );
  });

  test('B1: anything else asks for a retry', () {
    expect(
      describeLocationError(StateError('x')),
      'Could not get your location. Tap Retry.',
    );
  });
}
