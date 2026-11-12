import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/core/location.dart';

/// When a GPS wait ends. Riders indoors sat through the whole 25 s for a
/// reading they already had after five; these pin the shorter wait down.
void main() {
  const s = LocationService.settles;
  Duration sec(int n) => Duration(seconds: n);

  test('a 40 m reading ends the wait at once', () {
    expect(s(40, Duration.zero), isTrue);
    expect(s(12, sec(1)), isTrue);
  });

  test('a 100 m reading is held out for until five seconds, then taken', () {
    expect(s(80, sec(4)), isFalse);
    expect(s(80, sec(5)), isTrue);
    expect(s(100, sec(9)), isTrue);
  });

  test('anything worse keeps waiting; the timeout still decides', () {
    expect(s(101, sec(6)), isFalse);
    expect(s(400, sec(20)), isFalse);
  });
}
