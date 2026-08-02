import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import 'api_client.dart';

/// A position plus everything the server needs to judge whether to trust it.
class Fix {
  Fix({
    required this.latitude,
    required this.longitude,
    required this.accuracyM,
    required this.capturedAt,
    required this.isMocked,
    this.speedMps,
  });

  final double latitude;
  final double longitude;
  final double accuracyM;
  final DateTime capturedAt;
  final bool isMocked;
  final double? speedMps;

  Map<String, dynamic> toJson() => {
        'latitude': latitude,
        'longitude': longitude,
        'accuracyM': accuracyM,
        'capturedAt': capturedAt.toUtc().toIso8601String(),
        'isMocked': isMocked,
        if (speedMps != null) 'speedMps': speedMps,
      };

  factory Fix.from(Position p) => Fix(
        latitude: p.latitude,
        longitude: p.longitude,
        accuracyM: p.accuracy,
        capturedAt: p.timestamp,
        // Android reports mock providers; iOS has no equivalent, so this is
        // false there and the server's other checks carry the weight.
        isMocked: p.isMocked,
        speedMps: p.speed,
      );
}

class LocationDenied implements Exception {
  LocationDenied(this.message, {this.permanentlyDenied = false});
  final String message;
  final bool permanentlyDenied;
  @override
  String toString() => message;
}

/// Live device location, plus the background ping stream that evidences a run.
///
/// Nothing here decides whether a courier is "at" a site — that judgement is the
/// server's, because a value produced on the device can be whatever the device
/// wants it to be. This class only obtains the best fix it can and reports it
/// honestly, including the mock-provider flag.
class LocationService extends ChangeNotifier {
  LocationService(this._api);

  final ApiClient _api;

  StreamSubscription<Position>? _stream;
  String? _activeSampleId;
  Fix? _last;
  bool _tracking = false;

  Fix? get last => _last;
  bool get isTracking => _tracking;

  Future<void> ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw LocationDenied(
        'Location is switched off. Turn it on to record stages.',
      );
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      throw LocationDenied(
        'Location permission is permanently denied. Enable it in Settings.',
        permanentlyDenied: true,
      );
    }
    if (permission == LocationPermission.denied) {
      throw LocationDenied('Location permission is needed to record a stage.');
    }
  }

  /// A single fresh, high-accuracy fix — used when confirming arrival.
  Future<Fix> currentFix({Duration timeout = const Duration(seconds: 20)}) async {
    await ensurePermission();
    final position = await Geolocator.getCurrentPosition(
      locationSettings: LocationSettings(
        accuracy: LocationAccuracy.best,
        timeLimit: timeout,
      ),
    );
    final fix = Fix.from(position);
    _last = fix;
    notifyListeners();
    return fix;
  }

  /// Start streaming breadcrumbs for a run. These are what prove the journey
  /// actually happened, and what distance is billed from.
  Future<void> startTracking(String sampleId) async {
    await ensurePermission();
    await stopTracking();

    _activeSampleId = sampleId;
    _tracking = true;
    notifyListeners();

    _stream = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 50, // metres between updates — enough for a road route
      ),
    ).listen(
      (position) async {
        final fix = Fix.from(position);
        _last = fix;
        notifyListeners();
        try {
          await _api.post('/transport/ping', body: {
            ...fix.toJson(),
            if (_activeSampleId != null) 'sampleId': _activeSampleId,
          });
        } on ApiException {
          // A dropped ping is not worth interrupting the courier for; the next
          // one carries the route forward.
        }
      },
      onError: (_) {},
      cancelOnError: false,
    );
  }

  Future<void> stopTracking() async {
    await _stream?.cancel();
    _stream = null;
    _activeSampleId = null;
    if (_tracking) {
      _tracking = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _stream?.cancel();
    super.dispose();
  }
}
