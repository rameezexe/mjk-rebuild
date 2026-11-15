import 'dart:async';

import 'package:flutter/foundation.dart'
    show ChangeNotifier, TargetPlatform, defaultTargetPlatform;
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

  /// Restores a fix saved into a draft. Tolerant on purpose: a draft written by
  /// an older build may be missing a field, and losing the rider's position is
  /// better than refusing to reopen their work.
  factory Fix.fromJson(Map<String, dynamic> j) => Fix(
        latitude: (j['latitude'] as num).toDouble(),
        longitude: (j['longitude'] as num).toDouble(),
        accuracyM: (j['accuracyM'] as num?)?.toDouble() ?? 0,
        capturedAt:
            DateTime.tryParse('${j['capturedAt']}')?.toLocal() ?? DateTime.now(),
        isMocked: j['isMocked'] as bool? ?? false,
        speedMps: (j['speedMps'] as num?)?.toDouble(),
      );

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

/// What to tell the rider when [LocationService.currentFix] fails, in place of
/// the raw exception ("TimeoutException: No location fix within 25s").
String describeLocationError(Object e) {
  if (e is LocationDenied) return e.message;
  if (e is TimeoutException) {
    return 'Could not find your location. Move outside or near a window, '
        'then tap Retry.';
  }
  return 'Could not get your location. Tap Retry.';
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

  /// Accuracy we are willing to hand to the geofence, in metres. The fence is
  /// 300 m; a fix accurate to worse than this cannot decide the question either
  /// way, and accepting one is how "verified" arrivals ended up 2 km out.
  static const _wantedAccuracyM = 40.0;

  /// After [_settleFor], a reading this good is taken instead of waiting on.
  ///
  /// Indoors, or just after the phone wakes, the chip often never reaches
  /// [_wantedAccuracyM], and riders sat through the whole timeout only to be
  /// handed the reading they had after five seconds. 100 m is well inside what
  /// anything downstream needs: the server accepts up to 150 m and the lab
  /// radius is 400 m.
  static const _goodEnoughM = 100.0;
  static const _settleFor = Duration(seconds: 5);

  /// Whether a reading this accurate, this far into the wait, ends it.
  static bool settles(double accuracyM, Duration waited) =>
      accuracyM <= _wantedAccuracyM ||
      (waited >= _settleFor && accuracyM <= _goodEnoughM);

  /// A single fresh, high-accuracy fix — used when confirming arrival.
  ///
  /// getCurrentPosition returns the *first* thing the platform produces, which
  /// on Android is usually a cell-tower or wifi estimate hundreds of metres
  /// wide. So instead we open the stream and keep the best fix until it is
  /// good enough or the clock runs out. The GPS chip typically settles within a
  /// few seconds; waiting for it is the difference between checking a courier's
  /// arrival and guessing at it.
  Future<Fix> currentFix({Duration timeout = const Duration(seconds: 25)}) async {
    await ensurePermission();

    final done = Completer<Position>();
    final clock = Stopwatch()..start();
    Position? best;
    StreamSubscription<Position>? sub;
    Timer? deadline;
    Timer? settle;

    void finish() {
      if (done.isCompleted) return;
      if (best != null) {
        done.complete(best);
      } else {
        done.completeError(
          TimeoutException('No location fix within ${timeout.inSeconds}s'),
        );
      }
    }

    sub = Geolocator.getPositionStream(
      locationSettings: _settings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 0,
        // A reading a second while waiting. The 10 s route-tracking interval
        // meant a 25 s wait only ever saw two or three readings.
        interval: const Duration(seconds: 1),
      ),
    ).listen(
      (p) {
        if (best == null || p.accuracy < best!.accuracy) best = p;
        if (settles(best!.accuracy, clock.elapsed)) finish();
      },
      onError: (Object e) {
        if (best == null && !done.isCompleted) done.completeError(e);
      },
      cancelOnError: false,
    );

    deadline = Timer(timeout, finish);
    // A good-enough reading already in hand ends the wait at the five-second
    // mark, rather than at whenever the next one happens to arrive.
    settle = Timer(_settleFor, () {
      final b = best;
      if (b != null && settles(b.accuracy, clock.elapsed)) finish();
    });

    try {
      final position = await done.future;
      final fix = Fix.from(position);
      _last = fix;
      notifyListeners();
      return fix;
    } finally {
      deadline.cancel();
      settle.cancel();
      await sub.cancel();
    }
  }

  /// Platform settings for a location stream.
  ///
  /// On Android this is what keeps the stream alive once the courier locks the
  /// phone and drives. Without the foreground service Android stops delivering
  /// updates within a couple of minutes of the screen going off, which is why
  /// runs came back with almost no distance on them — the route was never
  /// recorded, not mis-measured.
  LocationSettings _settings({
    required LocationAccuracy accuracy,
    required int distanceFilter,
    bool foreground = false,
    Duration interval = const Duration(seconds: 10),
  }) {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: accuracy,
        distanceFilter: distanceFilter,
        // Google Play services gives noticeably better fixes than the bare
        // platform LocationManager where it is available.
        forceLocationManager: false,
        intervalDuration: interval,
        foregroundNotificationConfig: foreground
            ? const ForegroundNotificationConfig(
                notificationTitle: 'MJK Transport',
                notificationText: 'Recording your route for this run',
                notificationIcon: AndroidResource(
                  name: 'ic_launcher',
                  defType: 'mipmap',
                ),
                enableWakeLock: true,
                setOngoing: true,
              )
            : null,
      );
    }
    if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      return AppleSettings(
        accuracy: accuracy,
        distanceFilter: distanceFilter,
        allowBackgroundLocationUpdates: foreground,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: foreground,
      );
    }
    return LocationSettings(accuracy: accuracy, distanceFilter: distanceFilter);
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
      locationSettings: _settings(
        accuracy: LocationAccuracy.high,
        // Metres between updates. 25 follows a road closely enough to total up
        // a believable distance without flooding the API on a long run.
        distanceFilter: 25,
        foreground: true,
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
