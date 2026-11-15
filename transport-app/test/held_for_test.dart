import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/core/models.dart';

// C14: the "in the bag" pill rounds hours. The home screen's other C14
// changes are visual and checked on the phone.
void main() {
  test('time in the bag rounds hours instead of cutting them', () {
    final at = DateTime(2026, 11, 15, 8, 0);
    String? held(Duration d) => PendingSample(
      id: 'x',
      qrCode: 'q',
      collectedAt: at,
    ).heldForAt(at.add(d));
    expect(held(const Duration(hours: 14, minutes: 55)), '15 h');
    expect(held(const Duration(hours: 14, minutes: 10)), '14 h');
    expect(held(const Duration(hours: 1, minutes: 40)), '1 h 40 min');
    expect(held(const Duration(hours: 2)), '2 h');
    expect(held(const Duration(minutes: 20)), '20 min');
  });
}
