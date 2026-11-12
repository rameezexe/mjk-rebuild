import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:mjk_transport/core/api_client.dart';
import 'package:mjk_transport/core/collect_draft.dart';
import 'package:mjk_transport/core/models.dart';
import 'package:mjk_transport/core/sample_saver.dart';

/// The acceptance item that matters most in BUG-2: a save interrupted partway
/// through must be *completed* on resume, not started again.
///
/// Getting this wrong is not a cosmetic failure. Creating the sample and
/// recording its leg are separate calls, so a naive resume files a second
/// sample for the same child. And form photos accumulate server-side rather
/// than replace — `api/src/transport/samples.service.ts:1359` pushes onto
/// `formPhotoKeys` and refuses a sixth page — so re-uploading pages already
/// sent either duplicates them or fails with a complaint about page counts that
/// has nothing to do with anything the rider did.

class _FakeApi extends ApiClient {
  final List<String> calls = [];

  @override
  Future<dynamic> post(String path, {Object? body}) async {
    calls.add('POST $path');
    if (path == '/transport/samples') {
      return {
        'id': 's-1',
        'qrCode': '0001-ETBIC-MUM/2026',
        'status': 'COLLECTED',
        'legs': <dynamic>[],
      };
    }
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

  int countOf(String needle) => calls.where((c) => c.contains(needle)).length;

  /// Exact, because "POST /transport/samples" is a prefix of
  /// "POST /transport/samples/s-1/legs" and a substring match counts both.
  int countExact(String call) => calls.where((c) => c == call).length;

  int get creates => countExact('POST /transport/samples');
}

UploadFile _file(String name) =>
    UploadFile(name, Uint8List.fromList('bytes'.codeUnits));

CollectDraft _draft({int pages = 4}) => CollectDraft(
      qrCode: '0001-ETBIC-MUM/2026',
      labelCodes: const ['0001-ETBIC-MUM/ST/2026'],
      pickupKind: 'HOUSE',
      consentBy: 'SHARE_INDIA',
      boxPhoto: _file('box.jpg'),
      temperatureC: 4.0,
      formPages: [for (var i = 0; i < pages; i++) _file('form-$i.jpg')],
    );

SampleFormData _form({int annexurePages = 1}) => SampleFormData(
      annexure: [
        for (var i = 0; i < annexurePages; i++) _file('annexure-$i.jpg'),
      ],
      name: 'Aarav',
      sex: 'MALE',
      ageYears: 1,
      ageMonths: 4,
      nikshayId: null,
      projectId: null,
      city: ProgrammeCity(id: 1, name: 'Mumbai', districts: const [], labs: const []),
      tbDistrict: ProgrammeTbDistrict(id: 11, name: 'South', units: const []),
      treatmentUnit: null,
      fatherName: 'Ramesh',
      fatherMobile: '9000000000',
      motherName: null,
      motherMobile: null,
      guardianName: null,
      guardianMobile: null,
      specimens: const {'STOOL'},
      specimenOther: null,
      patientType: 'PUBLIC',
      irlLabId: 5,
      ackName: 'Ramesh',
      ackRelation: 'Father',
      signatureBytes: Uint8List.fromList('sig'.codeUnits),
    );

void main() {
  _onFileTests();

  group('a fresh save', () {
    test('creates the sample, records the leg, uploads every photo', () async {
      final api = _FakeApi();
      final saver = SampleSaver(api: api, draft: _draft());

      final id = await saver.save(_form(annexurePages: 2));

      expect(id, 's-1');
      expect(api.creates, 1);
      expect(api.countOf('/legs'), 1);
      expect(api.countOf('photos/form'), 4);
      expect(api.countOf('photos/annexure'), 2);
      expect(api.countOf('photos/box'), 1);
      expect(api.countOf('photos/signature'), 1);
    });

    test('reports its progress after every irreversible step', () async {
      // Each of these is a point a kill could land on, and the draft on disk
      // must never lag the server by more than one of them.
      final seen = <SaverProgress>[];
      final saver = SampleSaver(
        api: _FakeApi(),
        draft: _draft(pages: 1),
        onProgress: seen.add,
      );

      await saver.save(_form());

      // create, leg, annexure-0, box, form-0, signature.
      expect(seen.length, 6);
      expect(seen.first.sampleId, 's-1');
      expect(seen.first.legDone, isFalse);
      expect(seen[1].legDone, isTrue);
      expect(seen.last.uploaded,
          containsAll(['annexure-0', 'box', 'form-0', 'signature']));
    });
  });

  group('a save resumed after a kill', () {
    test('does not create a second sample for the same child', () async {
      final api = _FakeApi();
      final saver = SampleSaver.resume(
        api: api,
        draft: _draft(),
        from: const SaverProgress(sampleId: 's-1', legDone: true),
      );

      final id = await saver.save(_form());

      expect(id, 's-1');
      expect(api.creates, 0);
      expect(api.countOf('/legs'), 0);
    });

    test('re-sends only the form pages that never landed', () async {
      // Killed after 2 of 4 pages. The admin panel must end up showing four
      // pages, not six — this is the finding that makes `uploaded` mandatory
      // rather than an optimisation.
      final api = _FakeApi();
      final saver = SampleSaver.resume(
        api: api,
        draft: _draft(),
        from: const SaverProgress(
          sampleId: 's-1',
          legDone: true,
          uploaded: {'annexure-0', 'box', 'form-0', 'form-1'},
        ),
      );

      await saver.save(_form());

      expect(api.countOf('photos/form'), 2);
      expect(api.countOf('photos/annexure'), 0);
      expect(api.countOf('photos/box'), 0);
      // The signature had not been sent, so it still goes.
      expect(api.countOf('photos/signature'), 1);
    });

    test('re-sends only the annexure pages that never landed', () async {
      // Annexure pages accumulate on the leg like form pages, capped at five,
      // so the same rule holds: a page already sent is not sent again.
      final api = _FakeApi();
      final saver = SampleSaver.resume(
        api: api,
        draft: _draft(pages: 0),
        from: const SaverProgress(
          sampleId: 's-1',
          legDone: true,
          uploaded: {'annexure-0'},
        ),
      );

      await saver.save(_form(annexurePages: 3));

      expect(api.countOf('photos/annexure'), 2);
    });

    test('finishes the leg when the kill landed between create and leg',
        () async {
      final api = _FakeApi();
      final saver = SampleSaver.resume(
        api: api,
        draft: _draft(pages: 0),
        from: const SaverProgress(sampleId: 's-1'),
      );

      await saver.save(_form());

      expect(api.creates, 0);
      // This is the leg that `9001-ETBIC-TST/2026` never got.
      expect(api.countOf('/legs'), 1);
    });

    test('a resume that has nothing recorded behaves like a fresh save',
        () async {
      final api = _FakeApi();
      final saver = SampleSaver.resume(
        api: api,
        draft: _draft(pages: 0),
        from: const SaverProgress(),
      );

      await saver.save(_form());

      expect(api.creates, 1);
      expect(api.countOf('/legs'), 1);
    });
  });

  group('a later collection resumed after a kill', () {
    test('does not try to claim tubes it already claimed', () async {
      // Opening the round is what claims the tubes. A resume that opened it
      // again would be told the labels are already used — which is the right
      // answer to a genuine re-scan and the wrong one here.
      final api = _FakeApi();
      final draft = CollectDraft(
        qrCode: '0001-ETBIC-MUM/2026',
        sampleId: 's-1',
        labelCodes: const ['0001-ETBIC-MUM/TS1/2026'],
        pickupKind: 'HOUSE',
        consentBy: 'SHARE_INDIA',
        formPages: const [],
      );

      final saver = SampleSaver.resume(
        api: api,
        draft: draft,
        from: const SaverProgress(sampleId: 's-1', roundOpened: true),
      );

      await saver.saveRound(
        annexure: [_file('annexure-0.jpg')],
        ackName: 'Ramesh',
        ackRelation: 'Father',
      );

      expect(api.countOf('/rounds'), 0);
      expect(api.countOf('/legs'), 1);
    });

    test('a rescue opens no round at all, because there is nothing to claim',
        () async {
      final api = _FakeApi();
      final saver = SampleSaver(
        api: api,
        // No tubes: the sample exists and is only missing its leg.
        draft: CollectDraft(
          qrCode: '0001-ETBIC-MUM/2026',
          sampleId: 's-1',
          pickupKind: 'HOUSE',
          consentBy: 'SHARE_INDIA',
          formPages: const [],
        ),
      );

      await saver.saveRound(
        annexure: [_file('annexure-0.jpg')],
        ackName: 'Ramesh',
        ackRelation: 'Father',
      );

      expect(api.countOf('/rounds'), 0);
      expect(api.countOf('/legs'), 1);
      // A rescue records the visit's annexure like any other collection.
      expect(api.countOf('photos/annexure'), 1);
    });
  });

  group('a later collection', () {
    test("records this visit's annexure, after its leg", () async {
      // The server files a page on the newest collection leg, so the leg must
      // be in first or the pages would land on the previous visit.
      final api = _FakeApi();
      final saver = SampleSaver(
        api: api,
        draft: CollectDraft(
          qrCode: '0001-ETBIC-MUM/2026',
          sampleId: 's-1',
          labelCodes: const ['0001-ETBIC-MUM/TS1/2026'],
          pickupKind: 'HOUSE',
          consentBy: 'SHARE_INDIA',
          formPages: const [],
        ),
      );

      await saver.saveRound(
        annexure: [_file('annexure-0.jpg'), _file('annexure-1.jpg')],
        ackName: 'Ramesh',
        ackRelation: 'Father',
      );

      expect(api.countOf('photos/annexure'), 2);
      final leg = api.calls.indexWhere((c) => c.endsWith('/legs'));
      final firstPage = api.calls.indexWhere((c) => c.contains('photos/annexure'));
      expect(leg, lessThan(firstPage));
      // The referral form is the first visit's; a later one sends none.
      expect(api.countOf('photos/form'), 0);
    });
  });

  group('BUG-9: a leg the server kept although the reply was lost', () {
    test('a first collection carries on to the photos', () async {
      // Round 1 holds exactly the tube this draft scanned: the leg is ours.
      final api = _LostReplyApi(serverTrip: {
        'currentRound': 1,
        'labels': [
          {'code': '0001-ETBIC-MUM/ST/2026', 'specimenKind': 'STOOL', 'round': 1},
        ],
      });
      final saver = SampleSaver(api: api, draft: _draft());

      await saver.save(_form());

      expect(saver.progress.legDone, isTrue);
      expect(api.countOf('photos/annexure'), 1);
      expect(api.countOf('photos/form'), 4);
      expect(api.countOf('photos/signature'), 1);
    });

    test("refuses when the open trip is an older visit's", () async {
      // The patient was adopted after a 409 on create, and its open trip holds
      // other tubes. Carrying on would file this visit's annexure on that leg.
      final api = _LostReplyApi(serverTrip: {
        'currentRound': 1,
        'labels': [
          {'code': '0001-ETBIC-MUM/TS1/2026', 'specimenKind': 'SWAB_1', 'round': 1},
        ],
      });
      final saver = SampleSaver(api: api, draft: _draft());

      await expectLater(
        saver.save(_form()),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 409)),
      );
      expect(saver.progress.legDone, isFalse);
      expect(api.countOf('photos/'), 0);
    });

    test('a later visit is judged on its own round, not the first', () async {
      final api = _LostReplyApi(serverTrip: {
        'currentRound': 2,
        'labels': [
          {'code': '0001-ETBIC-MUM/ST/2026', 'specimenKind': 'STOOL', 'round': 1},
          {'code': '0001-ETBIC-MUM/TS1/2026', 'specimenKind': 'SWAB_1', 'round': 2},
        ],
        'legs': [
          {'id': 'l1', 'stage': 'COLLECT_FROM_POINT', 'round': 1, 'occurredAt': '2026-11-01T10:00:00.000Z'},
          {'id': 'l2', 'stage': 'SUBMIT_TO_LAB', 'round': 1, 'occurredAt': '2026-11-01T12:00:00.000Z'},
          {'id': 'l3', 'stage': 'COLLECT_FROM_POINT', 'round': 2, 'occurredAt': '2026-11-12T10:00:00.000Z'},
        ],
      });
      final saver = SampleSaver.resume(
        api: api,
        draft: CollectDraft(
          qrCode: '0001-ETBIC-MUM/2026',
          sampleId: 's-1',
          labelCodes: const ['0001-ETBIC-MUM/TS1/2026'],
          pickupKind: 'HOUSE',
          consentBy: 'SHARE_INDIA',
          formPages: const [],
        ),
        from: const SaverProgress(sampleId: 's-1', roundOpened: true),
      );

      await saver.saveRound(
        annexure: [_file('annexure-0.jpg')],
        ackName: 'Ramesh',
        ackRelation: 'Father',
      );

      expect(saver.progress.legDone, isTrue);
      expect(api.countOf('photos/annexure'), 1);
    });

    test('any other refusal still stops the save', () async {
      final api = _LostReplyApi(serverTrip: const {}, legStatus: 400);
      final saver = SampleSaver(api: api, draft: _draft());

      await expectLater(saver.save(_form()), throwsA(isA<ApiException>()));
      expect(api.countOf('GET'), 0);
    });
  });
}

/// The server already holds this trip's collect leg: posting it again is
/// refused, and reading the sample back shows what is there.
class _LostReplyApi extends _FakeApi {
  _LostReplyApi({required this.serverTrip, this.legStatus = 409});

  final Map<String, dynamic> serverTrip;
  final int legStatus;

  @override
  Future<dynamic> post(String path, {Object? body}) async {
    if (path.endsWith('/legs')) {
      calls.add('POST $path');
      throw ApiException(legStatus, 'That stage is already recorded');
    }
    return super.post(path, body: body);
  }

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    calls.add('GET $path');
    return {
      'id': 's-1',
      'qrCode': '0001-ETBIC-MUM/2026',
      'status': 'COLLECTED',
      'legs': [
        {'id': 'l1', 'stage': 'COLLECT_FROM_POINT', 'round': 1, 'occurredAt': '2026-11-12T10:00:00.000Z'},
      ],
      ...serverTrip,
    };
  }
}

/// The patient is already on file: creating it is refused, and reading it back
/// by serial shows which trip the draft's tubes were claimed on.
class _OnFileApi extends _FakeApi {
  _OnFileApi({required this.tubeRound});
  final int tubeRound;

  @override
  Future<dynamic> post(String path, {Object? body}) async {
    if (path == '/transport/samples') {
      calls.add('POST $path');
      throw ApiException(409, 'That QR code is already in use');
    }
    return super.post(path, body: body);
  }

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    calls.add('GET $path');
    return {
      'id': 's-1',
      'qrCode': '0001-ETBIC-MUM/2026',
      'status': 'COLLECTED',
      'currentRound': tubeRound,
      'legs': <dynamic>[],
      'labels': [
        {'code': '0001-ETBIC-MUM/ST/2026', 'specimenKind': 'STOOL', 'round': tubeRound},
      ],
    };
  }
}

void _onFileTests() {
  group('a "first collection" for a patient already on file', () {
    test("is refused when its tubes are on a later visit's trip", () async {
      // A second visit's leftover draft, reopened by 1.0.11's Resume as a new
      // patient. Adopting the record would file its photos on that visit.
      final api = _OnFileApi(tubeRound: 2);
      final saver = SampleSaver(api: api, draft: _draft());

      await expectLater(
        saver.save(_form()),
        throwsA(isA<ApiException>()
            .having((e) => e.code, 'code', 'DRAFT_IS_LATER_VISIT')),
      );
      expect(api.countOf('/legs'), 0);
      expect(api.countOf('UPLOAD'), 0);
    });

    test('is adopted when its tubes are on trip 1, as after a lost reply', () async {
      final api = _OnFileApi(tubeRound: 1);
      final saver = SampleSaver(api: api, draft: _draft());

      await saver.save(_form());

      expect(saver.progress.sampleId, 's-1');
      expect(api.countOf('/legs'), 1);
    });
  });
}

