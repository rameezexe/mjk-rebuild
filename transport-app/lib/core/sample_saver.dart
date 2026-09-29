import 'dart:typed_data';

import 'api_client.dart';
import 'models.dart';
import 'collect_draft.dart';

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

  final UploadFile annexure;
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

/// Handles the server-side steps of recording a collection: creating the
/// sample row, recording the collection leg, and uploading every photo.
///
/// Resumable: if the process fails partway through, pressing Save again picks
/// up from where it left off instead of starting over. The three resumable
/// fields are the only mutable state here — the screen owns everything else.
class SampleSaver {
  SampleSaver({required this.api, required this.draft});

  final ApiClient api;
  final CollectDraft draft;

  String? _sampleId;
  bool _legDone = false;
  final Set<String> _uploaded = {};

  /// Writes the sample, records the collection stage, and uploads all photos.
  /// Returns the sample ID that the screen can navigate to.
  ///
  /// Safe to call again after a failure — already-completed steps are skipped.
  Future<String> save(SampleFormData data) async {
    _sampleId ??= await _createSample(data);
    final sampleId = _sampleId!;

    if (!_legDone) {
      final d = draft;
      await api.post('/transport/samples/$sampleId/legs', body: {
        'stage': 'COLLECT_FROM_POINT',
        if (d.temperatureC != null) 'temperatureC': d.temperatureC,
        if (d.fix != null) ...{
          'latitude': d.fix!.latitude,
          'longitude': d.fix!.longitude,
          'accuracyM': d.fix!.accuracyM,
          'capturedAt': d.fix!.capturedAt.toUtc().toIso8601String(),
          'isMocked': d.fix!.isMocked,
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
    }

    // Photos last: the sample and its stage exist by now, so a failed upload
    // costs a retry rather than the whole collection.
    // The stage rides in the query string — that is where the endpoint reads
    // it from; sending it as a form field means the server sees no stage.
    await _put('annexure', 'annexure', data.annexure, sampleId);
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
      final existing = await api.get(
        '/transport/samples/by-qr/${Uri.encodeComponent(d.qrCode)}',
      ) as Map<String, dynamic>;
      return Sample.fromJson(existing).id;
    }
  }
}
