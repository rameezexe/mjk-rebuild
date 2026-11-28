import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/core/models.dart';

/// A5: the "Collected, not at lab" tile counts samples (tubes) when the server
/// sends them, and falls back to patients on an older server.
void main() {
  test('reads the tube counts', () {
    final c = QueueCounts.fromJson({
      'toSubmitToLab': 2,
      'completed': 5,
      'samples': {'inBag': 7, 'collectedToday': 3},
    });
    expect(c.samplesInBag, 7);
    expect(c.samplesCollectedToday, 3);
    expect(c.toSubmitToLab, 2);
  });

  test('an older server sends none', () {
    final c = QueueCounts.fromJson({'toSubmitToLab': 2, 'completed': 5});
    expect(c.samplesInBag, isNull);
    expect(c.samplesCollectedToday, isNull);
  });
}
