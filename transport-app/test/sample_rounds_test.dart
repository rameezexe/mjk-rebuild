import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/core/models.dart';

/// A patient's sheet of nine tubes is not filled in one visit: stool today, a
/// swab next week. Each visit is a round, and almost everything the rider's
/// screens ask about the journey is about the round in progress rather than the
/// patient's whole history. These are the places where confusing the two would
/// show the rider the wrong thing.

Map<String, dynamic> _leg(String stage, {int round = 1}) => {
      'id': '$stage-$round',
      'stage': stage,
      'round': round,
      'occurredAt': '2026-10-01T10:00:00.000Z',
    };

Map<String, dynamic> _tube(String kind, {int? round = 1, String? by}) => {
      'code': '0001-ETBIC-MUM/$kind/2026',
      'specimenKind': kind,
      'round': round,
      if (by != null) 'claimedBy': {'id': 'u1', 'name': by},
    };

Map<String, dynamic> _sample({
  int currentRound = 1,
  List<Map<String, dynamic>> legs = const [],
  List<Map<String, dynamic>> tubes = const [],
  List<String> specimenKinds = const [],
  String status = 'COLLECTED',
  String qrCode = '0001-ETBIC-MUM/2026',
}) => {
      'id': 's1',
      'qrCode': qrCode,
      'status': status,
      'currentRound': currentRound,
      'legs': legs,
      'labels': tubes,
      'specimenKinds': specimenKinds,
    };

void main() {
  group('a first collection', () {
    test('behaves exactly as it did before rounds existed', () {
      final s = Sample.fromJson(_sample(
        legs: [_leg('COLLECT_FROM_POINT')],
        tubes: [_tube('STOOL')],
        specimenKinds: ['STOOL'],
      ));
      expect(s.currentRound, 1);
      expect(s.hasStage(Stage.collectFromPoint), isTrue);
      expect(s.nextStage, Stage.submitToLab);
      expect(s.roundComplete, isFalse);
    });

    test('a server with no round fields still parses', () {
      // An old API response, or a cached one written before this release.
      final s = Sample.fromJson({
        'id': 's1',
        'qrCode': 'MJK-7QF3K9XB-M',
        'status': 'COLLECTED',
        'legs': [
          {
            'id': 'l1',
            'stage': 'COLLECT_FROM_POINT',
            'occurredAt': '2026-10-01T10:00:00.000Z',
          }
        ],
        'specimenKinds': ['STOOL'],
      });
      expect(s.currentRound, 1);
      expect(s.legs.single.round, 1);
      expect(s.hasStage(Stage.collectFromPoint), isTrue);
      // Nothing to come back to: a legacy sticker is one tube.
      expect(s.canCollectAnotherTube, isFalse);
      // With no tube rows, the bag is the whole specimen list.
      expect(s.currentSpecimenKinds, ['STOOL']);
    });
  });

  group('a second collection', () {
    final s = Sample.fromJson(_sample(
      currentRound: 2,
      status: 'COLLECTED',
      legs: [
        _leg('COLLECT_FROM_POINT'),
        _leg('SUBMIT_TO_LAB'),
        _leg('COLLECT_FROM_POINT', round: 2),
      ],
      tubes: [
        _tube('STOOL', by: 'Rider A'),
        _tube('SWAB_1', round: 2, by: 'Rider B'),
      ],
      specimenKinds: ['STOOL', 'SWAB_1'],
    ));

    test('the journey shown is this trip, not the finished one', () {
      expect(s.currentLegs.length, 1);
      expect(s.currentLegs.single.stage, Stage.collectFromPoint);
      // The giveaway bug: round 1 submitted to the lab a fortnight ago. If that
      // leg counted, today's swab would look as though it were already handed
      // over and the rider would never be asked to take it.
      expect(s.hasStage(Stage.submitToLab), isFalse);
      expect(s.nextStage, Stage.submitToLab);
    });

    test('the lab list asks only about the tube in the bag', () {
      // The stool is on the record but went to the lab on the first trip.
      // Asking the rider to tick it off would be asking about a tube they are
      // not holding.
      expect(s.specimenKinds, containsAll(['STOOL', 'SWAB_1']));
      expect(s.currentSpecimenKinds, ['SWAB_1']);
    });

    test('each tube remembers its trip and who collected it', () {
      expect(s.tubes.firstWhere((t) => t.specimenKind == 'STOOL').round, 1);
      expect(s.tubes.firstWhere((t) => t.specimenKind == 'SWAB_1').round, 2);
      expect(
        s.tubes.firstWhere((t) => t.specimenKind == 'SWAB_1').collectedByName,
        'Rider B',
      );
    });

    test('no further collection is offered mid-trip', () {
      // A tube is in a bag somewhere. Opening a third round now would leave two
      // trips both waiting on a handover.
      expect(s.roundComplete, isFalse);
      expect(s.canCollectAnotherTube, isFalse);
    });
  });

  group('offering the next tube', () {
    test('offered once the trip is finished, listing what is left', () {
      final s = Sample.fromJson(_sample(
        status: 'COMPLETED',
        legs: [_leg('COLLECT_FROM_POINT'), _leg('SUBMIT_TO_LAB')],
        tubes: [_tube('STOOL')],
        specimenKinds: ['STOOL'],
      ));
      expect(s.roundComplete, isTrue);
      expect(s.canCollectAnotherTube, isTrue);
      // The legacy single stool counts as Stool 1.
      expect(s.remainingSpecimenKinds, [
        'STOOL_2', 'STOOL_3', 'STOOL_4', //
        'SWAB_1', 'SWAB_2', 'SWAB_3', 'SWAB_4', 'SPUTUM',
      ]);
    });

    test('four stool tubes: one collected leaves the other three', () {
      final s = Sample.fromJson(_sample(
        status: 'COMPLETED',
        legs: [_leg('COLLECT_FROM_POINT'), _leg('SUBMIT_TO_LAB')],
        tubes: [_tube('STOOL_1'), _tube('STOOL_2')],
        specimenKinds: ['STOOL_1', 'STOOL_2'],
      ));
      expect(s.remainingSpecimenKinds, [
        'STOOL_3', 'STOOL_4', //
        'SWAB_1', 'SWAB_2', 'SWAB_3', 'SWAB_4', 'SPUTUM',
      ]);
    });

    test('not offered when the whole sheet is used up', () {
      final s = Sample.fromJson(_sample(
        status: 'COMPLETED',
        legs: [_leg('COLLECT_FROM_POINT'), _leg('SUBMIT_TO_LAB')],
        tubes: [
          for (final k in ['STOOL_1', 'STOOL_2', 'STOOL_3', 'STOOL_4',
            'SWAB_1', 'SWAB_2', 'SWAB_3', 'SWAB_4', 'SPUTUM'])
            _tube(k),
        ],
      ));
      expect(s.remainingSpecimenKinds, isEmpty);
      expect(s.canCollectAnotherTube, isFalse);
    });

    test('not offered for a legacy MJK sticker', () {
      final s = Sample.fromJson(_sample(
        qrCode: 'MJK-7QF3K9XB-M',
        status: 'COMPLETED',
        legs: [_leg('COLLECT_FROM_POINT'), _leg('SUBMIT_TO_LAB')],
      ));
      expect(s.roundComplete, isTrue);
      expect(s.canCollectAnotherTube, isFalse);
    });
  });

  group('adding tubes to the trip in the bag', () {
    test('offered once collected and before the lab', () {
      // The launch-day case: one tube scanned, patient saved, rest forgotten.
      final s = Sample.fromJson(_sample(
        legs: [_leg('COLLECT_FROM_POINT')],
        tubes: [_tube('STOOL_1')],
        specimenKinds: ['STOOL_1'],
      ));
      expect(s.canAddTubeToCurrentTrip, isTrue);
      expect(s.canCollectAnotherTube, isFalse);
      expect(s.remainingSpecimenKinds, contains('STOOL_2'));
    });

    test('offered mid-trip on a second visit too', () {
      final s = Sample.fromJson(_sample(
        currentRound: 2,
        legs: [
          _leg('COLLECT_FROM_POINT'),
          _leg('SUBMIT_TO_LAB'),
          _leg('COLLECT_FROM_POINT', round: 2),
        ],
        tubes: [_tube('STOOL_1'), _tube('SWAB_1', round: 2)],
      ));
      expect(s.canAddTubeToCurrentTrip, isTrue);
    });

    test('not offered once handed over at the lab', () {
      // The box is counted; a new tube is a new visit.
      final s = Sample.fromJson(_sample(
        status: 'COMPLETED',
        legs: [_leg('COLLECT_FROM_POINT'), _leg('SUBMIT_TO_LAB')],
        tubes: [_tube('STOOL_1')],
      ));
      expect(s.canAddTubeToCurrentTrip, isFalse);
      expect(s.canCollectAnotherTube, isTrue);
    });

    test('not offered before the collection is recorded', () {
      // Nothing to share evidence with; the rescue path handles this.
      final s = Sample.fromJson(_sample(tubes: [_tube('STOOL_1')]));
      expect(s.needsCollectionRecorded, isTrue);
      expect(s.canAddTubeToCurrentTrip, isFalse);
    });

    test('not offered when the sheet is used up', () {
      final s = Sample.fromJson(_sample(
        legs: [_leg('COLLECT_FROM_POINT')],
        tubes: [
          for (final k in ['STOOL_1', 'STOOL_2', 'STOOL_3', 'STOOL_4',
            'SWAB_1', 'SWAB_2', 'SWAB_3', 'SWAB_4', 'SPUTUM'])
            _tube(k),
        ],
      ));
      expect(s.canAddTubeToCurrentTrip, isFalse);
    });

    test('not offered for a legacy MJK sticker', () {
      final s = Sample.fromJson(_sample(
        qrCode: 'MJK-7QF3K9XB-M',
        legs: [_leg('COLLECT_FROM_POINT')],
      ));
      expect(s.canAddTubeToCurrentTrip, isFalse);
    });
  });

  group('a leftover second-visit draft', () {
    // The visit that scanned TS1: round 2 of a patient whose stool was round 1.
    const swab = ['0001-ETBIC-MUM/SWAB_1/2026'];

    test('is recognised once its visit is saved', () {
      final s = Sample.fromJson(_sample(
        currentRound: 2,
        legs: [
          _leg('COLLECT_FROM_POINT'),
          _leg('SUBMIT_TO_LAB'),
          _leg('COLLECT_FROM_POINT', round: 2),
        ],
        tubes: [_tube('STOOL_1'), _tube('SWAB_1', round: 2)],
      ));
      expect(s.hasRecordedCollectionOf(swab), isTrue);
    });

    test('still counts after that visit reached the lab', () {
      final s = Sample.fromJson(_sample(
        currentRound: 2,
        status: 'COMPLETED',
        legs: [
          _leg('COLLECT_FROM_POINT'),
          _leg('SUBMIT_TO_LAB'),
          _leg('COLLECT_FROM_POINT', round: 2),
          _leg('SUBMIT_TO_LAB', round: 2),
        ],
        tubes: [_tube('STOOL_1'), _tube('SWAB_1', round: 2)],
      ));
      expect(s.hasRecordedCollectionOf(swab), isTrue);
    });

    test('is not, while its tubes are claimed but the collection is not', () {
      // Interrupted between opening the round and recording the leg: the
      // draft is the only way back and must be kept.
      final s = Sample.fromJson(_sample(
        currentRound: 2,
        legs: [_leg('COLLECT_FROM_POINT'), _leg('SUBMIT_TO_LAB')],
        tubes: [_tube('STOOL_1'), _tube('SWAB_1', round: 2)],
      ));
      expect(s.hasRecordedCollectionOf(swab), isFalse);
    });

    test('is not, when its tubes were never claimed', () {
      // Killed before the round opened.
      final s = Sample.fromJson(_sample(
        legs: [_leg('COLLECT_FROM_POINT'), _leg('SUBMIT_TO_LAB')],
        tubes: [_tube('STOOL_1')],
      ));
      expect(s.hasRecordedCollectionOf(swab), isFalse);
    });

    test('needs every one of its tubes, and at least one', () {
      final s = Sample.fromJson(_sample(
        currentRound: 2,
        legs: [
          _leg('COLLECT_FROM_POINT'),
          _leg('SUBMIT_TO_LAB'),
          _leg('COLLECT_FROM_POINT', round: 2),
        ],
        tubes: [_tube('STOOL_1'), _tube('SWAB_1', round: 2)],
      ));
      expect(
          s.hasRecordedCollectionOf([...swab, '0001-ETBIC-MUM/SWAB_2/2026']),
          isFalse);
      expect(s.hasRecordedCollectionOf(const []), isFalse);
    });
  });

  group('a sample whose collection was never recorded', () {
    test('offers the way back', () {
      // The live example from the backlog: a sample row exists, six labels are
      // consumed, and no collect leg was ever written.
      final s = Sample.fromJson(_sample(
        tubes: [_tube('STOOL')],
        specimenKinds: ['STOOL'],
      ));
      expect(s.currentLegs, isEmpty);
      expect(s.needsCollectionRecorded, isTrue);
      // Not a repeat collection: this trip has not happened yet, so there is
      // nothing to come back for a *second* tube on.
      expect(s.canCollectAnotherTube, isFalse);
    });

    test('does not offer it once the collection is recorded', () {
      final s = Sample.fromJson(_sample(legs: [_leg('COLLECT_FROM_POINT')]));
      expect(s.needsCollectionRecorded, isFalse);
    });

    test('offers it for a later round that is missing its collection', () {
      // Round 2 was opened -- its tubes are claimed -- and then interrupted
      // before the leg landed. The same dead end, one trip along.
      final s = Sample.fromJson(_sample(
        currentRound: 2,
        legs: [_leg('COLLECT_FROM_POINT'), _leg('SUBMIT_TO_LAB')],
        tubes: [_tube('STOOL'), _tube('SWAB_1', round: 2)],
      ));
      expect(s.needsCollectionRecorded, isTrue);
    });

    test('a finished sample offers nothing to record', () {
      final s = Sample.fromJson(_sample(
        status: 'COMPLETED',
        legs: [_leg('COLLECT_FROM_POINT'), _leg('SUBMIT_TO_LAB')],
      ));
      expect(s.needsCollectionRecorded, isFalse);
      expect(s.nextStage, isNull);
    });
  });

  group('signers for a repeat visit', () {
    test('come from the contacts recorded on the first visit', () {
      final s = Sample.fromJson({
        ..._sample(),
        'fatherName': 'Ramesh',
        'guardianName': 'Sunita',
      });
      expect(s.signerOptions, {'Father': 'Ramesh', 'Guardian': 'Sunita'});
    });

    test('an empty contact is not offered', () {
      final s = Sample.fromJson({..._sample(), 'motherName': ''});
      expect(s.signerOptions, isEmpty);
    });
  });

  group('annexures across visits', () {
    Map<String, dynamic> collect(int round, List<String> keys) =>
        {..._leg('COLLECT_FROM_POINT', round: round), 'annexurePhotoKeys': keys};

    test('earlier visits are listed oldest first, the latest is not', () {
      final s = Sample.fromJson(_sample(currentRound: 3, legs: [
        collect(3, ['c1']),
        collect(1, ['a1', 'a2']),
        _leg('SUBMIT_TO_LAB'),
        collect(2, ['b1']),
      ]));
      expect(s.latestAnnexureKeys, ['c1']);
      expect(s.earlierAnnexures.map((l) => l.round), [1, 2]);
      expect(s.earlierAnnexures.first.annexurePhotoKeys, ['a1', 'a2']);
    });

    test('a visit with no pages is left out', () {
      final s = Sample.fromJson(_sample(currentRound: 2, legs: [
        collect(1, []),
        collect(2, ['b1']),
      ]));
      expect(s.earlierAnnexures, isEmpty);
    });

    test('earlier pages still show while the latest visit has none', () {
      final s = Sample.fromJson(_sample(currentRound: 2, legs: [
        collect(1, ['a1']),
        collect(2, []),
      ]));
      expect(s.latestAnnexureKeys, isEmpty);
      expect(s.earlierAnnexures.single.round, 1);
    });

    test('a first visit has no history', () {
      final s = Sample.fromJson(_sample(legs: [collect(1, ['a1'])]));
      expect(s.earlierAnnexures, isEmpty);
    });
  });

  group('location badge', () {
    SampleLeg leg(Map<String, dynamic> extra) => SampleLeg.fromJson(
        {..._leg('COLLECT_FROM_POINT'), 'geofenceOverridden': true, ...extra});

    test('a verified house pickup reads Location captured, not Unverified', () {
      // 9001-ETBIC-TST, 28 Nov 2026: admin said "Location captured", the app
      // said "Unverified" because every collection carries the override.
      expect(leg({'locationCheck': 'VERIFIED'}).locationLabel,
          'Location captured');
    });

    test('verified at a known site reads Verified', () {
      expect(
          leg({
            'locationCheck': 'VERIFIED',
            'distanceM': 40,
            'geofenceOverridden': false,
          }).locationLabel,
          'Verified');
    });

    test('a stale or missing reading reads Unverified', () {
      expect(leg({'locationCheck': 'STALE'}).locationLabel, 'Unverified');
      expect(leg({}).locationLabel, 'Unverified');
    });
  });
}
