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
    this.labelCodes = const [],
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

  /// The NGO tubes scanned for this patient, in scan order. Empty for a legacy
  /// MJK collection, which is how the saver tells the two apart.
  final List<String> labelCodes;
  final String pickupKind;
  final String? pickupName;
  final String? pickupLocationId;
  final Fix? fix;
  final UploadFile? boxPhoto;
  final double? temperatureC;
  final String consentBy;
  final List<UploadFile> formPages;
}
