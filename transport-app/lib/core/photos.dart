import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';

import 'api_client.dart';
import 'photo_stamp.dart';

/// Every photo the app can take, and where the API files it.
///
/// `form` belongs to the sample as a whole and `annexure` to the latest
/// collection, which the server finds itself; the rest belong to one stage of
/// the journey and are posted with a `stage` query parameter.
enum PhotoSlot {
  box('box', 'Sample box', stageScoped: true, editable: true),
  sample('sample', 'Sample', stageScoped: true),
  form('form', 'Consent form', stageScoped: false),
  annexure('annexure', 'Patient Annexure', stageScoped: false, editable: true);

  const PhotoSlot(
    this.wire,
    this.label, {
    required this.stageScoped,
    this.editable = false,
  });

  final String wire;
  final String label;
  final bool stageScoped;

  /// Whether the courier is offered crop and rotate after the shutter. On for
  /// the two the NGO reviews closely — the box and the annexure — and off for
  /// the consent form, which runs to five pages and does not need five trips
  /// through an editor.
  final bool editable;

  static PhotoSlot? fromWire(String? v) {
    if (v == null) return null;
    for (final s in PhotoSlot.values) {
      if (s.wire == v) return s;
    }
    return null;
  }
}

/// Camera capture, and recovery of a photo Android took but never handed back.
///
/// Cropping and rotation live in `screens/photo_edit_screen.dart` and are done
/// in Dart. Do not reach for image_cropper: it needs its activity declared in
/// the manifest and an AppCompat theme, and without both it throws on launch
/// and takes the process with it — couriers reported that as "the app closes
/// when I photograph the box".
/// A photo taken in the app: the bytes to upload, and the original file on disk.
///
/// The path points at the *unstamped* capture — text recognition should read
/// the display, not the caption we drew over the bottom of it.
class Captured {
  const Captured({required this.file, required this.path});
  final UploadFile file;
  final String path;
}

class Photos {
  Photos._();

  static const _store = FlutterSecureStorage();
  static const _pendingKey = 'photo.pending_slot';

  /// Take one photo. Returns null if the courier backed out of the camera.
  ///
  /// The slot is written down *before* the camera opens: Android may destroy
  /// this activity while the camera is in front, and on the way back in
  /// [recoverLost] needs to know which tile the photo belonged to. Without it a
  /// recovered sample shot could land in the box slot.
  /// A captured photo, plus where it landed on disk so OCR can read it.
  ///
  /// [edit] is offered the raw capture on [PhotoSlot.editable] slots, before
  /// the stamp goes on — rotating a stamped photo would stand the date and
  /// coordinates on their side. Returning null from it discards the photo, the
  /// same as backing out of the camera.
  static Future<Captured?> capture(
    PhotoSlot slot, {
    double? latitude,
    double? longitude,
    double? accuracyM,
    String? place,
    Future<Uint8List?> Function(Uint8List bytes)? edit,
    bool fromGallery = false,
  }) async {
    if (!kIsWeb) await _store.write(key: _pendingKey, value: slot.wire);
    try {
      final picked = await ImagePicker().pickImage(
        // A browser has no camera intent and falls back to a file chooser,
        // which is what the desktop demo wants anyway.
        // From the gallery when the page exists only as a picture -- sent on
        // WhatsApp after the paper left with the sample (A6).
        source: kIsWeb || fromGallery
            ? ImageSource.gallery
            : ImageSource.camera,
        imageQuality: 82,
        // Evidence, not photography: 1600px reads a number plate or a barcode
        // and keeps the upload small enough for a courier on mobile data.
        maxWidth: 1600,
      );
      if (picked == null) return null;

      var raw = await picked.readAsBytes();
      var sourcePath = picked.path;

      if (slot.editable && edit != null) {
        final edited = await edit(raw);
        if (edited == null) return null;
        if (!identical(edited, raw)) {
          raw = edited;
          // OCR reads from disk, so a cropped box photo has to reach disk too —
          // trimming to the display is exactly what makes a seven-segment
          // reading legible instead of one number among several.
          sourcePath = await _writeBeside(picked.path, edited) ?? picked.path;
        }
      }

      // Stamped before it is ever uploaded, so what the server stores and what
      // an auditor sees are the same pixels the courier captured.
      //
      // A gallery picture was not taken here or now, so it carries no position
      // and says where it came from: the time is when it was added.
      final stamped = PhotoStamp.apply(
        raw,
        at: DateTime.now(),
        latitude: fromGallery ? null : latitude,
        longitude: fromGallery ? null : longitude,
        accuracyM: fromGallery ? null : accuracyM,
        place: fromGallery ? 'Added from gallery' : place,
      );
      return Captured(
        file: UploadFile('${slot.wire}.jpg', stamped),
        path: sourcePath,
      );
    } finally {
      if (!kIsWeb) await _store.delete(key: _pendingKey);
    }
  }

  /// Writes edited bytes next to the original capture and returns the new path.
  ///
  /// Null on web or on any filesystem failure — the caller then falls back to
  /// the original path, which costs a sharper OCR attempt and nothing else.
  static Future<String?> _writeBeside(String original, Uint8List bytes) async {
    if (kIsWeb) return null;
    try {
      final target = '$original.edited.jpg';
      await File(target).writeAsBytes(bytes, flush: true);
      return target;
    } catch (_) {
      return null;
    }
  }

  /// A photo taken just before Android killed the app, with the slot it was
  /// meant for. Null when there is nothing waiting.
  static Future<({PhotoSlot slot, UploadFile file})?> recoverLost() async {
    if (kIsWeb) return null;
    try {
      final lost = await ImagePicker().retrieveLostData();
      final file = lost.file;
      if (lost.isEmpty || file == null) return null;

      final slot = PhotoSlot.fromWire(await _store.read(key: _pendingKey));
      await _store.delete(key: _pendingKey);
      // Without a slot there is no safe place to put it; a photo filed under
      // the wrong evidence heading is worse than one the courier retakes.
      if (slot == null) return null;

      return (slot: slot, file: UploadFile(file.name, await file.readAsBytes()));
    } catch (_) {
      // Nothing to recover, or the platform has no such concept. Not worth
      // interrupting the courier over.
      return null;
    }
  }
}
