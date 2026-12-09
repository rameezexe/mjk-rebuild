import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:mjk_transport/core/api_client.dart';
import 'package:mjk_transport/core/collect_draft.dart';
import 'package:mjk_transport/core/models.dart';
import 'package:mjk_transport/core/sample_saver.dart';

/// Repeat collection (Dec 2026): an admin asks for a tube already collected
/// to be collected again -- the lab rejected it, it leaked. The rider picks it
/// from the patient's record, scans no sticker, and collects it on a new trip.

Map<String, dynamic> _leg(String stage, int round) => {
      'id': '$stage-$round',
      'stage': stage,
      'round': round,
      'occurredAt': '2026-12-01T10:00:00.000Z',
    };

Map<String, dynamic> _repeat({int? round, String id = 'rp1'}) => {
      'id': id,
      'labelCode': '0001-ETBIC-MUM/ST-1/2026',
      'label': {'specimenKind': 'STOOL_1'},
      'note': 'Leaked',
      'round': round,
      if (round != null) 'collectedBy': {'id': 'u2', 'name': 'Second'},
    };

Map<String, dynamic> _sample({
  int currentRound = 1,
  required List<Map<String, dynamic>> legs,
  List<Map<String, dynamic>> repeats = const [],
}) =>
    {
      'id': 's-1',
      'qrCode': '0001-ETBIC-MUM/2026',
      'status': 'COLLECTED',
      'currentRound': currentRound,
      'specimenKinds': ['STOOL_1', 'SWAB_1'],
      'legs': legs,
      'labels': [
        {
          'code': '0001-ETBIC-MUM/ST-1/2026',
          'specimenKind': 'STOOL_1',
          'round': 1,
        },
        {
          'code': '0001-ETBIC-MUM/TS1/2026',
          'specimenKind': 'SWAB_1',
          'round': 1,
        },
      ],
      'repeats': repeats,
    };

class _FakeApi extends ApiClient {
  final List<String> calls = [];
  Object? roundBody;

  @override
  Future<dynamic> post(String path, {Object? body}) async {
    calls.add('POST $path');
    if (path.endsWith('/rounds')) roundBody = body;
    return <String, dynamic>{};
  }

  @override
  Future<dynamic> uploadBytes(
    String path, {
    required List<UploadFile> files,
    String field = 'file',
    Map<String, String> fields = const {},
  }) async {
    calls.add('UPLOAD $path');
    return <String, dynamic>{};
  }
}

void main() {
  group('the record', () {
    test('a pending repeat waits for the trip in the bag to finish', () {
      final inBag = Sample.fromJson(_sample(
        legs: [_leg('COLLECT_FROM_POINT', 1)],
        repeats: [_repeat()],
      ));
      expect(inBag.pendingRepeats, hasLength(1));
      expect(inBag.canCollectRepeat, isFalse);

      final atLab = Sample.fromJson(_sample(
        legs: [_leg('COLLECT_FROM_POINT', 1), _leg('SUBMIT_TO_LAB', 1)],
        repeats: [_repeat()],
      ));
      expect(atLab.canCollectRepeat, isTrue);
      expect(atLab.pendingRepeats.single.note, 'Leaked');
    });

    test('a repeat trip has the repeated tube in the bag, nothing else', () {
      final s = Sample.fromJson(_sample(
        currentRound: 2,
        legs: [
          _leg('COLLECT_FROM_POINT', 1),
          _leg('SUBMIT_TO_LAB', 1),
          _leg('COLLECT_FROM_POINT', 2),
        ],
        repeats: [_repeat(round: 2)],
      ));
      // Not Swab 1: that went to the lab on trip 1.
      expect(s.currentSpecimenKinds, ['STOOL_1']);
      expect(s.pendingRepeats, isEmpty);
      expect(s.hasRecordedRepeatsOf(['rp1']), isTrue);
    });

    test('a repeat collected but without its leg is not yet recorded', () {
      final s = Sample.fromJson(_sample(
        currentRound: 2,
        legs: [_leg('COLLECT_FROM_POINT', 1), _leg('SUBMIT_TO_LAB', 1)],
        repeats: [_repeat(round: 2)],
      ));
      expect(s.hasRecordedRepeatsOf(['rp1']), isFalse);
    });

    test('a server without repeats still parses', () {
      final json = _sample(legs: const [])..remove('repeats');
      expect(Sample.fromJson(json).repeats, isEmpty);
    });
  });

  test('the home list groups repeats by patient', () {
    final rows = PatientRepeats.fromRows([
      {
        'sampleId': 's-1',
        'qrCode': '0001-ETBIC-MUM/2026',
        'patientName': 'Aarav',
        'specimenKind': 'STOOL_1',
      },
      {
        'sampleId': 's-2',
        'qrCode': '0002-ETBIC-MUM/2026',
        'specimenKind': 'SWAB_1',
      },
      {
        'sampleId': 's-1',
        'qrCode': '0001-ETBIC-MUM/2026',
        'patientName': 'Aarav',
        'specimenKind': 'SWAB_2',
      },
    ]);
    expect(rows.map((r) => r.qrCode), [
      '0001-ETBIC-MUM/2026',
      '0002-ETBIC-MUM/2026',
    ]);
    expect(rows.first.specimenKinds, ['STOOL_1', 'SWAB_2']);
  });

  test('a repeat-only trip opens a round with repeatIds and no labels',
      () async {
    final api = _FakeApi();
    final saver = SampleSaver(
      api: api,
      draft: CollectDraft(
        qrCode: '0001-ETBIC-MUM/2026',
        sampleId: 's-1',
        repeatIds: const ['rp1'],
        pickupKind: 'HOUSE',
        consentBy: 'SHARE_INDIA',
        formPages: const [],
        temperatureC: 4,
      ),
    );
    await saver.saveRound(
      annexure: [UploadFile('a.jpg', Uint8List.fromList([1]))],
      ackName: 'Ramesh',
      ackRelation: 'Father',
    );
    expect(api.roundBody, {
      'repeatIds': ['rp1'],
    });
    expect(api.calls.where((c) => c.endsWith('/legs')), hasLength(1));
  });

  test('repeatIds survive a draft round trip', () async {
    final d = CollectDraft(
      qrCode: '0001-ETBIC-MUM/2026',
      sampleId: 's-1',
      repeatIds: const ['rp1', 'rp2'],
      pickupKind: 'HOUSE',
      consentBy: 'SHARE_INDIA',
      formPages: const [],
    );
    final back = await CollectDraft.fromJson(d.toJson());
    expect(back.repeatIds, ['rp1', 'rp2']);
    expect(back.labelCodes, isEmpty);
  });
}
