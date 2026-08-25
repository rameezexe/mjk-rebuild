import 'api_client.dart';
import 'location.dart';

/// Everything step one of a collection gathers, carried forward to the screens
/// that follow. Nothing is written to the server until step two completes.
class CollectDraft {
  CollectDraft({
    required this.qrCode,
    required this.pickupKind,
    required this.consentBy,
    required this.formPages,
    this.pickupName,
    this.pickupLocationId,
    this.fix,
    this.boxPhoto,
    this.temperatureC,
  });

  final String qrCode;
  final String pickupKind;
  final String? pickupName;
  final String? pickupLocationId;
  final Fix? fix;
  final UploadFile? boxPhoto;
  final double? temperatureC;
  final String consentBy;
  final List<UploadFile> formPages;
}
