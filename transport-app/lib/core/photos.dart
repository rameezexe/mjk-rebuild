import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';

import 'api_client.dart';
import 'photo_stamp.dart';

/// Every photo the app can take, and where the API files it.
///
/// `form` and `annexure` belong to the sample as a whole; the rest belong to
/// one stage of the journey and are posted with a `stage` query parameter.
enum PhotoSlot {
  box('box', 'Sample box', stageScoped: true),
  sample('sample', 'Sample', stageScoped: true),
  form('form', 'Referral form', stageScoped: false),
  annexure('annexure', 'Patient Annexure', stageScoped: false);

  const PhotoSlot(this.wire, this.label, {required this.stageScoped});

  final String wire;
  final String label;
  final bool stageScoped;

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
/// There is deliberately no cropping step. image_cropper needs its activity
/// declared in the manifest and an AppCompat theme; without both it throws on
/// launch and takes the process with it, which is exactly what couriers saw as
/// "the app closes when I photograph the box". Nothing here — a dial, a box, a
/// form — is improved by asking a courier to crop it.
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
  static Future<Captured?> capture(
    PhotoSlot slot, {
    double? latitude,
    double? longitude,
    double? accuracyM,
    String? place,
  }) async {
    if (!kIsWeb) await _store.write(key: _pendingKey, value: slot.wire);
    try {
      final picked = await ImagePicker().pickImage(
        // A browser has no camera intent and falls back to a file chooser,
        // which is what the desktop demo wants anyway.
        source: kIsWeb ? ImageSource.gallery : ImageSource.camera,
        imageQuality: 82,
        // Evidence, not photography: 1600px reads a number plate or a barcode
        // and keeps the upload small enough for a courier on mobile data.
        maxWidth: 1600,
      );
      if (picked == null) return null;

      // Stamped before it is ever uploaded, so what the server stores and what
      // an auditor sees are the same pixels the courier captured.
      final stamped = PhotoStamp.apply(
        await picked.readAsBytes(),
        at: DateTime.now(),
        latitude: latitude,
        longitude: longitude,
        accuracyM: accuracyM,
        place: place,
      );
      return Captured(
        file: UploadFile('${slot.wire}.jpg', stamped),
        path: picked.path,
      );
    } finally {
      if (!kIsWeb) await _store.delete(key: _pendingKey);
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
