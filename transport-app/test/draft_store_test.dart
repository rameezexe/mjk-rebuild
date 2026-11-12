import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signature/signature.dart';

import 'package:mjk_transport/core/api_client.dart';
import 'package:mjk_transport/core/collect_draft.dart';
import 'package:mjk_transport/core/draft_store.dart';
import 'package:mjk_transport/core/location.dart';
import 'package:mjk_transport/core/models.dart';
import 'package:mjk_transport/core/sample_saver.dart';

/// A draft exists so that losing the process does not lose a collection. These
/// cover the round trip itself — the part that can be tested without a phone —
/// and in particular the three things that would silently lose or corrupt work:
/// the saver's upload progress, the geography needed to reopen the form offline,
/// and the signature.

late Directory tmp;

UploadFile _photo(String name, String body) {
  final path = '${tmp.path}/$name';
  File(path).writeAsBytesSync(Uint8List.fromList(body.codeUnits));
  return UploadFile(name, Uint8List.fromList(body.codeUnits), path: path);
}

void main() {
  setUp(() => tmp = Directory.systemTemp.createTempSync('mjk-draft-test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  group('the collection draft', () {
    test('round-trips every field, reading photos back off disk', () async {
      final draft = CollectDraft(
        qrCode: '0001-ETBIC-MUM/2026',
        labelCodes: const ['0001-ETBIC-MUM/ST/2026'],
        pickupKind: 'HOSPITAL',
        pickupName: 'Hinduja',
        pickupLocationId: 'loc-1',
        fix: Fix(
          latitude: 19.07,
          longitude: 72.87,
          accuracyM: 8.5,
          capturedAt: DateTime.utc(2026, 10, 6, 16, 12),
          isMocked: false,
        ),
        boxPhoto: _photo('box.jpg', 'box-bytes'),
        temperatureC: 4.5,
        consentBy: 'MJK_NGO',
        formPages: [_photo('form-0.jpg', 'page-one')],
      );

      final back = await CollectDraft.fromJson(draft.toJson());

      expect(back.qrCode, '0001-ETBIC-MUM/2026');
      expect(back.labelCodes, ['0001-ETBIC-MUM/ST/2026']);
      expect(back.pickupKind, 'HOSPITAL');
      expect(back.pickupName, 'Hinduja');
      expect(back.pickupLocationId, 'loc-1');
      expect(back.temperatureC, 4.5);
      expect(back.consentBy, 'MJK_NGO');
      expect(back.fix!.latitude, closeTo(19.07, 1e-9));
      expect(back.fix!.accuracyM, closeTo(8.5, 1e-9));
      expect(back.fix!.isMocked, isFalse);
      // The photos are the reason an in-memory draft dies, so their bytes have
      // to come back, not just their names.
      expect(String.fromCharCodes(back.boxPhoto!.bytes), 'box-bytes');
      expect(String.fromCharCodes(back.formPages.single.bytes), 'page-one');
    });

    test('a photo whose file has gone is dropped, not fatal', () async {
      final box = _photo('box.jpg', 'box-bytes');
      final json = CollectDraft(
        qrCode: 'MJK-7QF3K9XB-M',
        pickupKind: 'HOUSE',
        consentBy: 'SHARE_INDIA',
        formPages: [_photo('form-0.jpg', 'gone')],
        boxPhoto: box,
      ).toJson();

      File('${tmp.path}/form-0.jpg').deleteSync();

      final back = await CollectDraft.fromJson(json);
      // Asked for one photo again beats losing the whole collection.
      expect(back.formPages, isEmpty);
      expect(back.boxPhoto, isNotNull);
      expect(back.qrCode, 'MJK-7QF3K9XB-M');
    });

    test('carries the identity the scan screen passed in as arguments',
        () async {
      // qrCode and the tubes are widget arguments, not screen state. A draft
      // that failed to record them would restore a collection with no patient.
      final back = await CollectDraft.fromJson(CollectDraft(
        qrCode: '0007-ETBIC-MUM/2026',
        sampleId: 's-1',
        labelCodes: const ['0007-ETBIC-MUM/TS1/2026'],
        pickupKind: 'HOUSE',
        consentBy: 'SHARE_INDIA',
        formPages: const [],
      ).toJson());
      expect(back.qrCode, '0007-ETBIC-MUM/2026');
      expect(back.sampleId, 's-1');
      expect(back.labelCodes, ['0007-ETBIC-MUM/TS1/2026']);
    });
  });

  group("the saver's progress", () {
    test('round-trips, including which photos are already uploaded', () {
      // This is the one that matters most. Form pages accumulate server-side
      // and cap at five, so a resume that forgets what it already sent either
      // duplicates the pages or fails with a message about page counts that has
      // nothing to do with anything the rider did.
      const progress = SaverProgress(
        sampleId: 's-1',
        legDone: true,
        roundOpened: false,
        uploaded: {'annexure-0', 'form-0', 'form-1'},
      );
      final back = SaverProgress.fromJson(progress.toJson());
      expect(back.sampleId, 's-1');
      expect(back.legDone, isTrue);
      expect(back.uploaded, {'annexure-0', 'form-0', 'form-1'});
    });

    test("reads a 1.0.9 draft's single annexure tag as the first page", () {
      // An upgrade can land on a phone holding a half-saved collection.
      // Reading the old tag as anything else would re-send the page.
      final back = SaverProgress.fromJson(const {
        'sampleId': 's-1',
        'legDone': true,
        'uploaded': ['annexure', 'box'],
      });
      expect(back.uploaded, {'annexure-0', 'box'});
    });

    test('an absent progress block means nothing was sent yet', () {
      final back = SaverProgress.fromJson(const {});
      expect(back.sampleId, isNull);
      expect(back.legDone, isFalse);
      expect(back.uploaded, isEmpty);
    });
  });

  group('the patient form', () {
    test('restores the city and district whole, so it can open offline', () async {
      // The form swallows its geography fetch when offline. Without the whole
      // subtree the dropdown gets a value it has no item for, which asserts —
      // a crash in exactly the no-signal conditions this feature is for.
      final city = ProgrammeCity.fromJson(const {
        'id': 1,
        'name': 'Mumbai',
        'districts': [
          {'id': 11, 'name': 'Mumbai South', 'units': [{'name': 'TU-1'}]},
        ],
        'labs': [{'id': 5, 'name': 'IRL Mumbai'}],
      });

      final back = await FormDraft.fromJson(FormDraft(
        city: city,
        tbDistrict: city.districts.single,
        treatmentUnit: 'TU-1',
        irlLabId: 5,
      ).toJson());

      expect(back.city!.name, 'Mumbai');
      expect(back.city!.districts.single.name, 'Mumbai South');
      expect(back.city!.districts.single.units, ['TU-1']);
      expect(back.city!.labs.single.name, 'IRL Mumbai');
      expect(back.tbDistrict!.id, 11);
      expect(back.irlLabId, 5);
    });

    test('round-trips the annexure pages in the order taken', () async {
      final back = await FormDraft.fromJson(FormDraft(annexure: [
        _photo('annexure-1.jpg', 'first'),
        _photo('annexure-2.jpg', 'second'),
      ]).toJson());

      expect(back.annexure.map((f) => String.fromCharCodes(f.bytes)),
          ['first', 'second']);
    });

    test("reads a 1.0.9 draft's single annexure as the first page", () async {
      final old = _photo('annexure.jpg', 'legacy');
      final back = await FormDraft.fromJson({'annexure': old.path});

      expect(back.annexure.single.path, old.path);
    });

    test('drops an annexure page whose file has gone', () async {
      final kept = _photo('annexure-1.jpg', 'kept');
      final back = await FormDraft.fromJson({
        'annexurePages': ['${tmp.path}/gone.jpg', kept.path],
      });

      expect(back.annexure.single.path, kept.path);
    });

    test('restores the signature as strokes, not an image', () async {
      final points = [
        Point(const Offset(10, 20), PointType.tap, 0.5),
        Point(const Offset(11, 22), PointType.move, 0.8),
      ];
      final back = await FormDraft.fromJson(
          FormDraft(signaturePoints: points).toJson());

      expect(back.signaturePoints.length, 2);
      expect(back.signaturePoints.first.offset.dx, 10);
      expect(back.signaturePoints.first.type, PointType.tap);
      expect(back.signaturePoints.last.pressure, closeTo(0.8, 1e-9));
      expect(back.signaturePoints.last.type, PointType.move);
    });

    test('round-trips the fields a rider types', () async {
      final back = await FormDraft.fromJson(FormDraft(
        name: 'Aarav',
        sex: 'MALE',
        ageYears: '1',
        ageMonths: '4',
        nikshayId: '123',
        fatherName: 'Ramesh',
        fatherMobile: '9000000000',
        specimens: const {'STOOL', 'SWAB_1'},
        patientType: 'PUBLIC',
        ackRelation: 'Father',
      ).toJson());

      expect(back.name, 'Aarav');
      // Split, because "1 year 4 months" and "1 year" are clinically different.
      expect(back.ageYears, '1');
      expect(back.ageMonths, '4');
      expect(back.specimens, {'STOOL', 'SWAB_1'});
      expect(back.ackRelation, 'Father');
    });
  });

  group('the snapshot', () {
    CollectionDraftSnapshot snap({DateTime? startedAt, int step = 1}) =>
        CollectionDraftSnapshot(
          startedAt: startedAt ?? DateTime.now(),
          step: step,
          draft: CollectDraft(
            qrCode: '0001-ETBIC-MUM/2026',
            pickupKind: 'HOUSE',
            consentBy: 'SHARE_INDIA',
            formPages: const [],
          ),
        );

    test('declares the schema version it was written with', () {
      expect(snap().toJson()['schemaVersion'], DraftStore.schemaVersion);
    });

    test('remembers which step to reopen', () async {
      final back = await CollectionDraftSnapshot.fromJson(snap(step: 2).toJson());
      expect(back.step, 2);
      expect(back.draft.qrCode, '0001-ETBIC-MUM/2026');
    });

    test('a draft older than two days reports itself stale', () async {
      final old = snap(startedAt: DateTime.now().subtract(const Duration(hours: 49)));
      expect(old.isStale, isTrue);
      expect(snap().isStale, isFalse);
    });
  });

  group('a leftover draft', () {
    // Patient on file: stool on trip 1, then TS1 on trip 2, both recorded.
    final patient = Sample.fromJson({
      'id': 's-1',
      'qrCode': '0001-ETBIC-MUM/2026',
      'status': 'COLLECTED',
      'currentRound': 2,
      'legs': [
        for (final (stage, round) in [
          ('COLLECT_FROM_POINT', 1),
          ('SUBMIT_TO_LAB', 1),
          ('COLLECT_FROM_POINT', 2),
        ])
          {'id': '$stage-$round', 'stage': stage, 'round': round, 'occurredAt': '2026-11-12T18:48:00.000Z'},
      ],
      'labels': [
        {'code': '0001-ETBIC-MUM/ST-1/2026', 'specimenKind': 'STOOL_1', 'round': 1},
        {'code': '0001-ETBIC-MUM/TS1/2026', 'specimenKind': 'SWAB_1', 'round': 2},
      ],
    });

    CollectionDraftSnapshot snap(
            {String? sampleId, String? savedAs, List<String> tubes = const ['0001-ETBIC-MUM/TS1/2026']}) =>
        CollectionDraftSnapshot(
          startedAt: DateTime(2026, 11, 13, 0, 18),
          step: 1,
          draft: CollectDraft(
            qrCode: '0001-ETBIC-MUM/2026',
            sampleId: sampleId,
            labelCodes: tubes,
            pickupKind: 'HOUSE',
            consentBy: 'SHARE_INDIA',
            formPages: const [],
          ),
          progress: SaverProgress(sampleId: savedAs),
        );

    test("a saved second visit's draft is a leftover", () {
      expect(snap(sampleId: 's-1').isLeftoverOf(patient), isTrue);
    });

    test('so is one that 1.0.11 Resume re-saved without the patient id', () {
      expect(snap().isLeftoverOf(patient), isTrue);
    });

    test("a first collection this phone is part-way through saving is not", () {
      // Its leg is in but its photos may not be; resuming is what sends them.
      expect(
          snap(savedAs: 's-1', tubes: const ['0001-ETBIC-MUM/ST-1/2026'])
              .isLeftoverOf(patient),
          isFalse);
    });

    test('a visit whose tubes are not recorded is not', () {
      expect(snap(tubes: const ['0001-ETBIC-MUM/TS2/2026']).isLeftoverOf(patient), isFalse);
    });
  });
}

