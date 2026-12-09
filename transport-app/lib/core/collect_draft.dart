import 'dart:io';

import 'package:path/path.dart';

import 'api_client.dart';
import 'location.dart';

/// Everything step one of a collection gathers, carried forward to the screens
/// that follow. Nothing is written to the server until step two completes.
///
/// Held in memory only for the length of one collection — there is no draft
/// queue on disk, so closing the app mid-collection loses it.
class CollectDraft {
  CollectDraft({
    required this.qrCode,
    required this.pickupKind,
    required this.consentBy,
    required this.formPages,
    this.sampleId,
    this.labelCodes = const [],
    this.repeatIds = const [],
    this.pickupName,
    this.pickupLocationId,
    this.fix,
    this.boxPhoto,
    this.temperatureC,
  });

  /// The patient-level identity: the serial for an NGO collection, the sticker
  /// code itself for a legacy MJK one. What the server stores and what the app
  /// shows and looks up — never sent alongside [labelCodes], which the server
  /// rejects outright.
  final String qrCode;

  /// Set when this is a **later** trip for a patient already on file — stool on
  /// the first visit, a swab on this one. Null for a first collection, which is
  /// how the saver tells whether to create a sample or open a round on one.
  final String? sampleId;

  /// The NGO tubes scanned for this patient, in scan order. Empty for a legacy
  /// MJK collection, which is how the saver tells the two apart.
  final List<String> labelCodes;

  /// Repeats (`TubeRepeat.id`) this trip collects again. No sticker is
  /// scanned for one, so a repeat-only trip has empty [labelCodes].
  final List<String> repeatIds;
  final String pickupKind;
  final String? pickupName;
  final String? pickupLocationId;
  final Fix? fix;
  final UploadFile? boxPhoto;
  final double? temperatureC;
  final String consentBy;
  final List<UploadFile> formPages;

  /// Everything except the photo bytes, which are files on disk referenced by
  /// path. A draft's job is to survive the process being killed, and rewriting
  /// two megabytes of JPEG on every keystroke-debounced checkpoint would stall
  /// the UI at the exact moment Android is about to kill it.
  Map<String, dynamic> toJson() => {
        'qrCode': qrCode,
        'sampleId': sampleId,
        'labelCodes': labelCodes,
        'repeatIds': repeatIds,
        'pickupKind': pickupKind,
        'pickupName': pickupName,
        'pickupLocationId': pickupLocationId,
        'fix': fix?.toJson(),
        'temperatureC': temperatureC,
        'consentBy': consentBy,
        'boxPhoto': boxPhoto?.path,
        'formPages': [for (final p in formPages) p.path],
      };

  /// Rebuilds a draft, reading each photo back off disk.
  ///
  /// A photo whose file has gone — cleared by the OS, or a draft half-written
  /// when the process died — is dropped rather than failing the whole restore.
  /// The rider is then asked for that one photo again instead of losing the
  /// entire collection, which is the whole point of this.
  static Future<CollectDraft> fromJson(Map<String, dynamic> j) async {
    Future<UploadFile?> read(String? path) async {
      if (path == null) return null;
      final f = File(path);
      if (!await f.exists()) return null;
      return UploadFile(basename(path), await f.readAsBytes(), path: path);
    }

    final pages = <UploadFile>[];
    for (final p in (j['formPages'] as List? ?? const [])) {
      final file = await read(p as String?);
      if (file != null) pages.add(file);
    }

    return CollectDraft(
      qrCode: j['qrCode'] as String,
      sampleId: j['sampleId'] as String?,
      labelCodes:
          [for (final c in (j['labelCodes'] as List? ?? const [])) c as String],
      repeatIds:
          [for (final c in (j['repeatIds'] as List? ?? const [])) c as String],
      pickupKind: j['pickupKind'] as String,
      pickupName: j['pickupName'] as String?,
      pickupLocationId: j['pickupLocationId'] as String?,
      fix: j['fix'] == null
          ? null
          : Fix.fromJson(j['fix'] as Map<String, dynamic>),
      boxPhoto: await read(j['boxPhoto'] as String?),
      temperatureC: (j['temperatureC'] as num?)?.toDouble(),
      consentBy: j['consentBy'] as String,
      formPages: pages,
    );
  }
}
