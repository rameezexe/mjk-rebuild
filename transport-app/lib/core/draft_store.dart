import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart' show Offset;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:signature/signature.dart';

import 'api_client.dart';
import 'collect_draft.dart';
import 'models.dart';
import 'sample_saver.dart';

/// Persists an in-progress collection so that losing the process does not lose
/// the rider's work.
///
/// Why this exists: a collection takes several minutes, holds up to seven photos
/// in memory while driving the camera, and runs on a cheap handset. Android kills
/// backgrounded apps under memory pressure, so a rider who checks a message for
/// thirty seconds could return to an empty form and have to ask a family for a
/// second specimen from a child. Nothing in the app wrote a draft before this.
///
/// **Deliberately not `LocalCache`.** `core/auth.dart` clears that on sign-out,
/// and a 401 mid-collection would erase the draft at the exact moment it matters
/// most. This lives in its own directory with its own lifetime.
///
/// Layout, under `<appDocumentsDirectory>/collect-draft/`:
///
/// ```
/// meta.json      everything that is not a photo
/// box.jpg        written once, at capture
/// annexure-<ms>.jpg …   one per page, named by capture time (see sample_form_screen)
/// form-0.jpg …
/// ```
///
/// Photos are written **once, at capture**, and checkpoints rewrite only
/// `meta.json`. They are 1600px JPEGs at q82 — up to 3.5 MB for a full set — and
/// rewriting that on a keystroke debounce would stall the UI at the moment the
/// OS is about to kill the process.
class DraftStore {
  DraftStore._();
  static final DraftStore instance = DraftStore._();

  /// Bumped whenever the shape of [meta.json] changes incompatibly. A draft
  /// written by an older build is discarded with a plain message rather than
  /// migrated: guessing at a half-known shape risks saving a collection whose
  /// fields have quietly moved, and that is worse than asking the rider to
  /// start again.
  static const schemaVersion = 1;

  /// Past this, the resume card leads with Discard and shows the age. A draft
  /// this old is usually a rider who moved on, and offering Resume first invites
  /// them to file today's tube under a visit from two days ago.
  static const staleAfter = Duration(hours: 48);

  Directory? _dir;

  // Navigation, typing and saver progress can checkpoint together. Keep their
  // atomic renames in order, and let clear wait for all pending checkpoints.
  Future<void> _writes = Future<void>.value();

  Future<void> _writeInOrder(Future<void> Function() action) {
    final operation = _writes.then((_) => action());
    _writes = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<Directory> _directory() async {
    final existing = _dir;
    if (existing != null) return existing;
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'collect-draft'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return _dir = dir;
  }

  Future<File> _meta() async =>
      File(p.join((await _directory()).path, 'meta.json'));

  Future<bool> exists() async => (await _meta()).exists();

  /// Writes a photo into the draft directory and hands back a file-backed copy.
  ///
  /// Called at capture, before anything else, so the bytes are on disk from the
  /// first moment they exist in memory.
  Future<UploadFile> writePhoto(String name, UploadFile file) async {
    final dir = await _directory();
    final path = p.join(dir.path, name);
    await File(path).writeAsBytes(file.bytes, flush: true);
    return UploadFile(file.filename, file.bytes, path: path);
  }

  /// Replaces `meta.json`. Cheap by design — a few kilobytes of JSON.
  ///
  /// Written to a temporary file and renamed, because rename is atomic on the
  /// filesystem: a kill halfway through a direct write would leave truncated
  /// JSON, and a draft that cannot be parsed is a draft that is gone.
  Future<void> save(CollectionDraftSnapshot snapshot) {
    final json = jsonEncode(snapshot.toJson());
    return _writeInOrder(() async {
      final meta = await _meta();
      final tmp = File('${meta.path}.tmp');
      await tmp.writeAsString(json, flush: true);
      await tmp.rename(meta.path);
    });
  }

  /// Reads the draft back, or null when there is none.
  ///
  /// Returns null — rather than throwing — for a draft that is unparseable or
  /// written by an older build, and clears it on the way out. The caller's job
  /// is to offer a resume, and there is nothing here to offer.
  Future<CollectionDraftSnapshot?> load() async {
    await _writes;
    final meta = await _meta();
    if (!await meta.exists()) return null;
    try {
      final json =
          jsonDecode(await meta.readAsString()) as Map<String, dynamic>;
      if (json['schemaVersion'] != schemaVersion) {
        await clear();
        return null;
      }
      return await CollectionDraftSnapshot.fromJson(json);
    } catch (_) {
      await clear();
      return null;
    }
  }

  /// Removes the draft and every photo with it. Called on a successful save and
  /// when the rider discards.
  Future<void> clear() => _writeInOrder(() async {
    final dir = await _directory();
    if (await dir.exists()) await dir.delete(recursive: true);
    _dir = null;
  });
}

/// One in-progress collection, as it sits on disk.
///
/// Carries the identity fields explicitly: `qrCode` and the scanned tubes arrive
/// as widget arguments from the scan screen rather than living in screen state,
/// so a draft that did not record them would restore a collection with no
/// patient attached to it.
class CollectionDraftSnapshot {
  const CollectionDraftSnapshot({
    required this.startedAt,
    required this.step,
    required this.draft,
    this.form,
    this.uiPage = 0,
    this.progress = const SaverProgress(),
  });

  final DateTime startedAt;

  /// 1 while the rider is on the collection screen, 2 once they have moved on to
  /// the patient form. Decides which screen a resume reopens.
  final int step;

  /// Local form page. Optional for compatibility with existing handset drafts.
  final int uiPage;

  final CollectDraft draft;

  /// Step two's fields. Null until the rider gets there.
  final FormDraft? form;

  /// How far the save got, if it had started. This is what makes a resume
  /// *complete* an interrupted save rather than start a second one.
  final SaverProgress progress;

  bool get isStale =>
      DateTime.now().difference(startedAt) > DraftStore.staleAfter;

  /// Whether this draft is only a leftover of a collection [patient] already
  /// holds, and can be cleared without losing anything.
  ///
  /// True when the draft's own tubes sit on a trip whose collection is
  /// recorded -- see [Sample.hasRecordedCollectionOf] -- with one exception: a
  /// first collection this phone has started saving. Its progress names the
  /// sample it created, and it may still have photos to send; resuming is
  /// what finishes it. Without that progress the phone never created the
  /// record, so a recorded collection holding these tubes was saved some other
  /// way: a second visit whose draft 1.0.11 never cleared, or one that its
  /// Resume reopened as a new patient and re-saved without the patient's id.
  bool isLeftoverOf(Sample patient) {
    final ownFirstSave = draft.sampleId == null && progress.sampleId != null;
    if (ownFirstSave) return false;
    // A repeat-only visit scanned no tubes; its repeats answer instead.
    if (draft.labelCodes.isEmpty) {
      return patient.hasRecordedRepeatsOf(draft.repeatIds);
    }
    return patient.hasRecordedCollectionOf(draft.labelCodes);
  }

  Map<String, dynamic> toJson() => {
    'schemaVersion': DraftStore.schemaVersion,
    'startedAt': startedAt.toIso8601String(),
    'step': step,
    'uiPage': uiPage,
    'draft': draft.toJson(),
    'form': form?.toJson(),
    'progress': progress.toJson(),
  };

  static Future<CollectionDraftSnapshot> fromJson(
    Map<String, dynamic> j,
  ) async => CollectionDraftSnapshot(
    startedAt: DateTime.tryParse('${j['startedAt']}') ?? DateTime.now(),
    step: j['step'] as int? ?? 1,
    uiPage: j['uiPage'] as int? ?? 0,
    draft: await CollectDraft.fromJson(j['draft'] as Map<String, dynamic>),
    form: j['form'] == null
        ? null
        : await FormDraft.fromJson(j['form'] as Map<String, dynamic>),
    progress: j['progress'] == null
        ? const SaverProgress()
        : SaverProgress.fromJson(j['progress'] as Map<String, dynamic>),
  );
}

/// Step two's fields, as text rather than as the form's live controllers.
class FormDraft {
  const FormDraft({
    this.annexure = const [],
    this.name,
    this.sex,
    this.ageYears,
    this.ageMonths,
    this.nikshayId,
    this.projectId,
    this.city,
    this.tbDistrict,
    this.treatmentUnit,
    this.fatherName,
    this.fatherMobile,
    this.motherName,
    this.motherMobile,
    this.guardianName,
    this.guardianMobile,
    this.specimens = const {},
    this.specimenOther,
    this.patientType,
    this.irlLabId,
    this.ackRelation,
    this.signaturePoints = const [],
  });

  /// This visit's annexure pages, in the order taken.
  final List<UploadFile> annexure;
  final String? name;
  final String? sex;
  final String? ageYears;
  final String? ageMonths;
  final String? nikshayId;
  final String? projectId;

  /// The chosen city and district as their **whole subtrees**, not just an id.
  ///
  /// The form fetches its geography and swallows the failure when offline, so
  /// `_cities` can be empty on resume. Handing a dropdown a value it has no item
  /// for trips an assertion — a crash, in exactly the no-signal conditions this
  /// feature exists for. Seeding the lists from these means the form opens
  /// intact with no network at all, and the fetch replaces them when it lands.
  final ProgrammeCity? city;
  final ProgrammeTbDistrict? tbDistrict;

  final String? treatmentUnit;
  final String? fatherName;
  final String? fatherMobile;
  final String? motherName;
  final String? motherMobile;
  final String? guardianName;
  final String? guardianMobile;
  final Set<String> specimens;
  final String? specimenOther;
  final String? patientType;
  final int? irlLabId;
  final String? ackRelation;

  /// The signature as the strokes that drew it, not as a PNG.
  ///
  /// It only becomes an image at save time. Keeping the points is a few
  /// kilobytes, restores into a pad the rider can still correct, and avoids
  /// rasterising a bitmap on every checkpoint.
  final List<Point> signaturePoints;

  Map<String, dynamic> toJson() => {
    'annexurePages': [for (final f in annexure) f.path],
    'name': name,
    'sex': sex,
    'ageYears': ageYears,
    'ageMonths': ageMonths,
    'nikshayId': nikshayId,
    'projectId': projectId,
    'city': city?.toJson(),
    'tbDistrict': tbDistrict?.toJson(),
    'treatmentUnit': treatmentUnit,
    'fatherName': fatherName,
    'fatherMobile': fatherMobile,
    'motherName': motherName,
    'motherMobile': motherMobile,
    'guardianName': guardianName,
    'guardianMobile': guardianMobile,
    'specimens': specimens.toList(),
    'specimenOther': specimenOther,
    'patientType': patientType,
    'irlLabId': irlLabId,
    'ackRelation': ackRelation,
    'signature': [
      for (final pt in signaturePoints)
        {
          'x': pt.offset.dx,
          'y': pt.offset.dy,
          'p': pt.pressure,
          't': pt.type.index,
        },
    ],
  };

  static Future<FormDraft> fromJson(Map<String, dynamic> j) async {
    // A draft saved by 1.0.9 holds a single `annexure` path; it becomes the
    // first page.
    final paths = [
      for (final x in (j['annexurePages'] as List? ?? [j['annexure']]))
        if (x != null) x as String,
    ];
    final annexure = <UploadFile>[];
    for (final path in paths) {
      final f = File(path);
      // A photo whose file has gone is dropped rather than failing the restore:
      // being asked for one photo again beats losing the whole collection.
      if (await f.exists()) {
        annexure.add(
          UploadFile(p.basename(path), await f.readAsBytes(), path: path),
        );
      }
    }

    return FormDraft(
      annexure: annexure,
      name: j['name'] as String?,
      sex: j['sex'] as String?,
      ageYears: j['ageYears'] as String?,
      ageMonths: j['ageMonths'] as String?,
      nikshayId: j['nikshayId'] as String?,
      projectId: j['projectId'] as String?,
      city: j['city'] == null
          ? null
          : ProgrammeCity.fromJson(j['city'] as Map<String, dynamic>),
      tbDistrict: j['tbDistrict'] == null
          ? null
          : ProgrammeTbDistrict.fromJson(
              j['tbDistrict'] as Map<String, dynamic>,
            ),
      treatmentUnit: j['treatmentUnit'] as String?,
      fatherName: j['fatherName'] as String?,
      fatherMobile: j['fatherMobile'] as String?,
      motherName: j['motherName'] as String?,
      motherMobile: j['motherMobile'] as String?,
      guardianName: j['guardianName'] as String?,
      guardianMobile: j['guardianMobile'] as String?,
      specimens: {
        for (final s in (j['specimens'] as List? ?? const [])) s as String,
      },
      specimenOther: j['specimenOther'] as String?,
      patientType: j['patientType'] as String?,
      irlLabId: j['irlLabId'] as int?,
      ackRelation: j['ackRelation'] as String?,
      signaturePoints: [
        for (final pt in (j['signature'] as List? ?? const []))
          Point(
            Offset(
              ((pt as Map<String, dynamic>)['x'] as num).toDouble(),
              (pt['y'] as num).toDouble(),
            ),
            PointType.values[(pt['t'] as int?) ?? PointType.move.index],
            ((pt)['p'] as num?)?.toDouble() ?? 1,
          ),
      ],
    );
  }
}

/// Bytes for a photo restored from a draft, for callers that only have a path.
Future<Uint8List?> readDraftPhoto(String? path) async {
  if (path == null) return null;
  final f = File(path);
  return await f.exists() ? f.readAsBytes() : null;
}
