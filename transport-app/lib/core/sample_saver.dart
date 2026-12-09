import 'dart:typed_data';

import 'api_client.dart';
import 'models.dart';
import 'collect_draft.dart';
import 'location.dart';

/// Pages of the patient's Annexure kept per visit. At least one is required;
/// the server holds the same ceiling (`ANNEXURE_PAGES_MAX`).
const annexurePagesMax = 9;

/// Parameters the screen passes to [SampleSaver.save] once all form fields
/// are validated. Keeps the method signature from growing indefinitely.
class SampleFormData {
  const SampleFormData({
    required this.annexure,
    required this.name,
    required this.sex,
    required this.ageYears,
    required this.ageMonths,
    required this.nikshayId,
    required this.projectId,
    required this.city,
    required this.tbDistrict,
    required this.treatmentUnit,
    required this.fatherName,
    required this.fatherMobile,
    required this.motherName,
    required this.motherMobile,
    required this.guardianName,
    required this.guardianMobile,
    required this.specimens,
    required this.specimenOther,
    required this.patientType,
    required this.irlLabId,
    required this.ackName,
    required this.ackRelation,
    required this.signatureBytes,
  });

  /// This visit's annexure, page by page — at least one.
  final List<UploadFile> annexure;
  final String name;
  final String sex;
  final int? ageYears;
  final int? ageMonths;
  final String? nikshayId;
  final String? projectId;
  final ProgrammeCity city;
  final ProgrammeTbDistrict tbDistrict;
  final String? treatmentUnit;
  final String? fatherName;
  final String? fatherMobile;
  final String? motherName;
  final String? motherMobile;
  final String? guardianName;
  final String? guardianMobile;
  final Set<String> specimens;
  final String? specimenOther;
  final String patientType;
  final int irlLabId;
  /// Who signed, taken from the parent/guardian block above rather than typed —
  /// the signer is always one of the contacts already recorded there.
  final String ackName;
  final String ackRelation;
  final Uint8List? signatureBytes;
}

/// How far a save got, so an interrupted one can carry on instead of starting
/// over and creating a second sample.
class SaverProgress {
  const SaverProgress({
    this.sampleId,
    this.legDone = false,
    this.roundOpened = false,
    this.uploaded = const {},
  });

  final String? sampleId;
  final bool legDone;
  final bool roundOpened;

  /// The upload tags already accepted by the server — `annexure-0`, `box`,
  /// `signature`, `form-0`… Form and annexure pages are the ones that must be
  /// here: re-sending a page adds a duplicate rather than replacing it.
  final Set<String> uploaded;

  Map<String, dynamic> toJson() => {
        'sampleId': sampleId,
        'legDone': legDone,
        'roundOpened': roundOpened,
        'uploaded': uploaded.toList(),
      };

  factory SaverProgress.fromJson(Map<String, dynamic> j) => SaverProgress(
        sampleId: j['sampleId'] as String?,
        legDone: j['legDone'] as bool? ?? false,
        roundOpened: j['roundOpened'] as bool? ?? false,
        uploaded: {
          // A draft saved by 1.0.9 tagged its one annexure `annexure`; that
          // is this build's first page.
          for (final t in (j['uploaded'] as List? ?? const []))
            t == 'annexure' ? 'annexure-0' : t as String,
        },
      );
}

/// Handles the server-side steps of recording a collection: creating the
/// sample row, recording the collection leg, and uploading every photo.
///
/// Resumable: if the process fails partway through, pressing Save again picks
/// up from where it left off instead of starting over. The three resumable
/// fields are the only mutable state here — the screen owns everything else.
class SampleSaver {
  SampleSaver({
    required this.api,
    required this.draft,
    this.onProgress,
    this.locate,
  });

  /// Picks up a save that was interrupted, rather than starting a new one.
  ///
  /// Without this a resumed draft would create a *second* sample for the same
  /// patient, or re-upload form pages that are already on the server — and
  /// because form pages accumulate server-side and cap at five
  /// (`api/src/transport/samples.service.ts:1359`), the second attempt would
  /// either duplicate the pages or fail outright with a message about page
  /// counts that has nothing to do with anything the rider did.
  SampleSaver.resume({
    required this.api,
    required this.draft,
    required SaverProgress from,
    this.onProgress,
    this.locate,
  })  : _sampleId = from.sampleId,
        _legDone = from.legDone,
        _roundOpened = from.roundOpened {
    _uploaded.addAll(from.uploaded);
  }

  final ApiClient api;
  final CollectDraft draft;

  /// Fired after every server step that cannot be undone — the sample is
  /// created, the leg is in, each photo lands — so the draft on disk is never
  /// more than one step behind the server. Without it a kill between two steps
  /// resumes from the wrong place.
  final void Function(SaverProgress)? onProgress;

  /// Takes a new GPS reading for the collection leg. Null in tests, and then
  /// the draft's own reading is sent as before.
  ///
  /// The draft's reading is taken when the collect screen opens, and a
  /// collection takes two hours or more; the server calls anything older than
  /// two minutes STALE, so nearly every collection showed as Unverified. The
  /// leg is the moment of hand-over, so it gets a reading from the Save tap.
  final Future<Fix> Function()? locate;

  /// How long the draft's reading is reused before a new one is asked for --
  /// the same 90 s the lab hand-over uses, under the server's 120 s rule with
  /// room for the save to travel.
  static const _reuseFixFor = Duration(seconds: 90);

  /// The position to record the collection leg with. Falls back to the
  /// draft's reading when GPS fails: the server still judges it, and the rider
  /// can still save -- a missing reading must never block a collection.
  Future<Fix?> _legFix() async {
    final old = draft.fix;
    if (old != null &&
        DateTime.now().difference(old.capturedAt) < _reuseFixFor) {
      return old;
    }
    final get = locate;
    if (get == null) return old;
    try {
      return await get();
    } catch (_) {
      return old;
    }
  }

  String? _sampleId;
  bool _legDone = false;
  bool _roundOpened = false;
  final Set<String> _uploaded = {};

  SaverProgress get progress => SaverProgress(
        sampleId: _sampleId,
        legDone: _legDone,
        roundOpened: _roundOpened,
        uploaded: Set.of(_uploaded),
      );

  void _checkpoint() => onProgress?.call(progress);

  /// Records a collection against a sample that already exists.
  ///
  /// Two callers, told apart by whether the draft carries any tubes:
  ///
  /// - **A later collection** (tubes scanned) — the swab taken a fortnight after
  ///   the stool. Opens a new round, which is what claims those tubes.
  /// - **A rescue** (no tubes) — a sample whose collect leg was never recorded,
  ///   because creating the sample and recording its leg are two calls and the
  ///   rider was interrupted between them. There is nothing to claim and no new
  ///   round to open: the round already exists and is simply missing its leg.
  ///
  /// Either way the remaining steps are the same. Each records this visit's
  /// annexure — every visit has its own — but not the referral form, which
  /// the first visit's paperwork covers for the episode.
  /// Resumable like [save], which matters more here: a repeat's tubes are
  /// claimed by step one, so a rider who retries must not be told the labels are
  /// already used.
  Future<String> saveRound({
    required List<UploadFile> annexure,
    required String ackName,
    required String ackRelation,
    Uint8List? signatureBytes,
  }) async {
    final sampleId = draft.sampleId!;

    // No tubes means there is no round to open -- see the doc comment above.
    // A repeat counts as a tube here: it is collected on a new trip too, just
    // with no sticker scanned for it.
    final opensRound =
        draft.labelCodes.isNotEmpty || draft.repeatIds.isNotEmpty;
    if (!_roundOpened && opensRound) {
      try {
        await api.post(
          '/transport/samples/$sampleId/rounds',
          body: {
            if (draft.labelCodes.isNotEmpty) 'labelCodes': draft.labelCodes,
            if (draft.repeatIds.isNotEmpty) 'repeatIds': draft.repeatIds,
          },
        );
      } on ApiException catch (e) {
        // 409 on a retry means this rider's own earlier attempt already claimed
        // the tubes and fell over later. Pressing Save again must carry on from
        // the leg, not stop at "already collected for this patient" -- which is
        // the correct answer to a genuine re-scan and the wrong one here.
        if (e.statusCode != 409) rethrow;
      }
      _roundOpened = true;
      _checkpoint();
    }

    if (!_legDone) {
      final d = draft;
      final fix = await _legFix();
      await _postCollectLeg(sampleId, {
        'stage': 'COLLECT_FROM_POINT',
        if (d.temperatureC != null) 'temperatureC': d.temperatureC,
        if (fix != null) ...{
          'latitude': fix.latitude,
          'longitude': fix.longitude,
          'accuracyM': fix.accuracyM,
          'capturedAt': fix.capturedAt.toUtc().toIso8601String(),
          'isMocked': fix.isMocked,
        },
        'ackName': ackName,
        'ackDesignation': ackRelation,
        // Same as a first collection: a house has no facility to geofence
        // against, so the leg is explicitly unverified rather than silently so.
        'geofenceOverridden': true,
      });
      _legDone = true;
      _checkpoint();
    }

    // After the leg: the server files the pages on the newest collection leg,
    // which is this visit's only once it has been recorded.
    await _putAnnexure(annexure, sampleId);
    if (draft.boxPhoto != null) {
      await _put('box', 'box', draft.boxPhoto!, sampleId, staged: true);
    }
    if (signatureBytes != null && !_uploaded.contains('signature')) {
      await _put(
        'signature',
        'signature',
        UploadFile('signature.jpg', signatureBytes),
        sampleId,
        staged: true,
      );
    }

    return sampleId;
  }

  /// Writes the sample, records the collection stage, and uploads all photos.
  /// Returns the sample ID that the screen can navigate to.
  ///
  /// Safe to call again after a failure — already-completed steps are skipped.
  Future<String> save(SampleFormData data) async {
    if (_sampleId == null) {
      _sampleId = await _createSample(data);
      _checkpoint();
    }
    final sampleId = _sampleId!;

    if (!_legDone) {
      final d = draft;
      final fix = await _legFix();
      await _postCollectLeg(sampleId, {
        'stage': 'COLLECT_FROM_POINT',
        if (d.temperatureC != null) 'temperatureC': d.temperatureC,
        if (fix != null) ...{
          'latitude': fix.latitude,
          'longitude': fix.longitude,
          'accuracyM': fix.accuracyM,
          'capturedAt': fix.capturedAt.toUtc().toIso8601String(),
          'isMocked': fix.isMocked,
        },
        'ackName': data.ackName,
        'ackDesignation': data.ackRelation,
        // No facility, so nothing to geofence against, so always an override.
        //
        // A collection has no `facilityId` to send. `pickupLocationId` is a
        // PickupLocation uuid -- a place a rider named once, with no link to
        // the programme's facility list -- and the leg's `facilityId` is a
        // Facility `hfid`, an int. Sending the former as the latter failed
        // validation outright ("facilityId must be an integer number") and
        // broke every collection at a remembered spot; nothing was verified
        // by it even in principle. The facility suggestions on the pickup
        // field do carry an hfid, and wiring one through is what would make
        // this check real -- until then, claiming otherwise would only turn a
        // hard error into a silently unverified leg.
        'geofenceOverridden': true,
      });
      _legDone = true;
      _checkpoint();
    }

    // Photos last: the sample and its stage exist by now, so a failed upload
    // costs a retry rather than the whole collection.
    // The stage rides in the query string — that is where the endpoint reads
    // it from; sending it as a form field means the server sees no stage.
    await _putAnnexure(data.annexure, sampleId);
    if (draft.boxPhoto != null) {
      await _put('box', 'box', draft.boxPhoto!, sampleId, staged: true);
    }
    for (var i = 0; i < draft.formPages.length; i++) {
      await _put('form-$i', 'form', draft.formPages[i], sampleId);
    }
    if (data.signatureBytes != null && !_uploaded.contains('signature')) {
      await _put(
        'signature',
        'signature',
        UploadFile('signature.jpg', data.signatureBytes!),
        sampleId,
        staged: true,
      );
    }

    return sampleId;
  }

  /// Records this trip's collect leg, treating "already recorded" as done when
  /// the leg on the server is this rider's own (BUG-9).
  ///
  /// On weak signal the server can record the leg and the reply still time
  /// out. The retry then gets a 409, and before this the rider was stuck on it
  /// for good: every press of Save asked for the same leg again.
  ///
  /// A 409 alone does not prove the leg is ours. `_createSample` adopts an
  /// existing patient on its own 409, and that patient's open trip may be an
  /// older visit; carrying on there would file this visit's annexure on that
  /// visit's leg. So the trip is checked by its tubes, which the server claimed
  /// into the current round from exactly this draft's scan -- an older visit
  /// never holds them. No tubes (a legacy MJK sticker, or a rescue) means
  /// there is nothing to compare, and those only ever reach this trip.
  /// Deliberately not by time: a phone clock that is off would decide it.
  Future<void> _postCollectLeg(String sampleId, Map<String, dynamic> body) async {
    try {
      await api.post('/transport/samples/$sampleId/legs', body: body);
    } on ApiException catch (e) {
      if (e.statusCode != 409) rethrow;
      final json = await api.get('/transport/samples/$sampleId')
          as Map<String, dynamic>;
      final sample = Sample.fromJson(json);
      final thisTrip = sample.tubes
          .where((t) => (t.round ?? 1) == sample.currentRound)
          .map((t) => t.code)
          .toSet();
      final repeatsThisTrip = sample.repeats
          .where((r) => r.round == sample.currentRound)
          .map((r) => r.id)
          .toSet();
      final ours = sample.hasStage(Stage.collectFromPoint) &&
          draft.labelCodes.every(thisTrip.contains) &&
          draft.repeatIds.every(repeatsThisTrip.contains);
      if (!ours) rethrow;
    }
  }

  Future<void> _putAnnexure(List<UploadFile> pages, String sampleId) async {
    for (var i = 0; i < pages.length; i++) {
      await _put('annexure-$i', 'annexure', pages[i], sampleId);
    }
  }

  Future<void> _put(
    String tag,
    String slot,
    UploadFile file,
    String sampleId, {
    bool staged = false,
  }) async {
    if (_uploaded.contains(tag)) return;
    await api.uploadBytes(
      '/transport/samples/$sampleId/photos/$slot'
      '${staged ? '?stage=COLLECT_FROM_POINT' : ''}',
      files: [file],
    );
    _uploaded.add(tag);
    _checkpoint();
  }

  /// Creates the sample row, or adopts the one a previous attempt already made.
  ///
  /// A 409 means this QR was used — almost always by this same rider seconds
  /// ago on an attempt that fell over further down. Looking it up and continuing
  /// is right; the server rejects it if the sample belongs to someone else.
  Future<String> _createSample(SampleFormData data) async {
    final d = draft;
    try {
      final json = await api.post('/transport/samples', body: {
        // One or the other, never both: the server rejects a request carrying
        // an MJK code and NGO labels at once. For an NGO collection it derives
        // the sample's identity from the labels, so `qrCode` is ours alone.
        if (d.labelCodes.isEmpty) 'qrCode': d.qrCode,
        if (d.labelCodes.isNotEmpty) 'labelCodes': d.labelCodes,
        'pickupKind': d.pickupKind,
        if (d.pickupName != null) 'pickupName': d.pickupName,
        if (d.pickupLocationId != null) 'pickupLocationId': d.pickupLocationId,
        if (d.fix != null) 'latitude': d.fix!.latitude,
        if (d.fix != null) 'longitude': d.fix!.longitude,
        'consentBy': d.consentBy,
        'patientName': data.name,
        'sex': data.sex,
        if (data.ageYears != null) 'ageYears': data.ageYears,
        if (data.ageMonths != null) 'ageMonths': data.ageMonths,
        if (data.nikshayId != null) 'nikshayId': data.nikshayId,
        if (data.projectId != null) 'projectId': data.projectId,
        'city': data.city.name,
        'tbDistrict': data.tbDistrict.name,
        if (data.treatmentUnit != null) 'treatmentUnit': data.treatmentUnit,
        if (data.fatherName != null) 'fatherName': data.fatherName,
        if (data.fatherMobile != null) 'fatherMobile': data.fatherMobile,
        if (data.motherName != null) 'motherName': data.motherName,
        if (data.motherMobile != null) 'motherMobile': data.motherMobile,
        if (data.guardianName != null) 'guardianName': data.guardianName,
        if (data.guardianMobile != null) 'guardianMobile': data.guardianMobile,
        'specimenKinds': data.specimens.toList(),
        if (data.specimenOther != null) 'specimenOther': data.specimenOther,
        'patientType': data.patientType,
        'irlLabId': data.irlLabId,
      }) as Map<String, dynamic>;
      return Sample.fromJson(json).id;
    } on ApiException catch (e) {
      if (e.statusCode != 409) rethrow;
      // Encoded, not interpolated: an NGO serial contains slashes, and raw they
      // would split into extra path segments and 404 instead of reaching the
      // handler -- on the one path that only runs when a rider is retrying.
      final existing = Sample.fromJson(await api.get(
        '/transport/samples/by-qr/${Uri.encodeComponent(d.qrCode)}',
      ) as Map<String, dynamic>);

      // A first collection claims its tubes into trip 1, always. This draft's
      // tubes on a later trip mean they were collected on a later visit, and
      // the draft is that visit's leftover reopened as a new patient -- which
      // build 1.0.11 did on Resume. Adopting the record would carry on past
      // the visit's already-recorded leg (BUG-9) and file this form's
      // photos on a finished visit, so stop before anything is sent.
      final laterTrip = existing.tubes.any((t) =>
          d.labelCodes.contains(t.code) && (t.round ?? 1) > 1);
      if (laterTrip) {
        throw ApiException(
          409,
          "This patient's later visit is already recorded. "
          'Discard this collection.',
          code: 'DRAFT_IS_LATER_VISIT',
        );
      }
      return existing.id;
    }
  }
}
