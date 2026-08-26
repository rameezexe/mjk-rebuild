import 'api_client.dart';
import 'location.dart';

const submitGeofenceM = 400.0;

/// Human-readable distance: kilometres once it passes 1 km, metres below that.
/// Keeps a far-away lab from reading as "25000 m".
String formatDistanceM(double m) =>
    m >= 1000 ? '${(m / 1000).toStringAsFixed(1)} km' : '${m.round()} m';

/// An IRL lab with the courier's distance to it at check-in time.
class IrlLab {
  const IrlLab({
    required this.id,
    required this.name,
    required this.city,
    this.distanceM,
  });

  final int id;
  final String name;
  final String city;
  final double? distanceM;

  factory IrlLab.fromJson(Map<String, dynamic> j) => IrlLab(
        id: j['id'] as int,
        name: j['name'] as String,
        city: j['city'] as String,
        distanceM: j['distanceM'] == null
            ? null
            : (j['distanceM'] as num).toDouble(),
      );
}

/// Session object carried through all three submit steps.
class SubmitDraft {
  SubmitDraft({
    required this.lab,
    required this.fix,
    this.boxPhoto,
    this.temperatureC,
    this.geofenceOverridden = false,
  });

  final IrlLab lab;
  final Fix fix;
  final UploadFile? boxPhoto;
  final double? temperatureC;
  final bool geofenceOverridden;
}
