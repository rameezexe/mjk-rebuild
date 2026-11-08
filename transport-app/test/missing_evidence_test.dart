import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/core/models.dart';

/// BUG-5: photos upload after the leg, so a stage can be recorded with its
/// evidence lost. The detail screen offers back exactly what is missing.
void main() {
  SampleLeg leg(String stage, {String? box, String? signature}) =>
      SampleLeg.fromJson({
        'id': 'leg-1',
        'stage': stage,
        'occurredAt': '2026-11-09T05:00:00.000Z',
        'boxPhotoKey': box,
        'ackSignatureKey': signature,
      });

  test('a complete collection is missing nothing', () {
    expect(leg('COLLECT_FROM_POINT', box: 'b', signature: 's').missingEvidence,
        isEmpty);
  });

  test('a collection missing both asks for both', () {
    expect(leg('COLLECT_FROM_POINT').missingEvidence, ['box', 'signature']);
  });

  test('at the lab only the signature is required', () {
    // The box photo is optional at check-in, so its absence is not a failure.
    expect(leg('SUBMIT_TO_LAB', signature: 's').missingEvidence, isEmpty);
    expect(leg('SUBMIT_TO_LAB').missingEvidence, ['signature']);
  });
}
