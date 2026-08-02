/// Response shapes from the transport API.
library;

class CurrentUser {
  CurrentUser({
    required this.id,
    required this.email,
    required this.role,
    this.name,
  });

  final String id;
  final String email;
  final String role;
  final String? name;

  bool get isAdmin => role == 'ADMIN';

  factory CurrentUser.fromJson(Map<String, dynamic> json, {String? name}) =>
      CurrentUser(
        id: json['id'] as String,
        email: json['email'] as String,
        role: json['role'] as String,
        name: name ?? json['name'] as String?,
      );
}

class Site {
  Site({
    required this.hfid,
    required this.name,
    this.address,
    this.district,
    this.type,
    this.latitude,
    this.longitude,
  });

  final int hfid;
  final String name;
  final String? address;
  final String? district;
  final String? type;
  final double? latitude;
  final double? longitude;

  bool get isLab => type == 'PVTLAB';
  bool get hasLocation => latitude != null && longitude != null;

  factory Site.fromJson(Map<String, dynamic> json) => Site(
        hfid: json['hfid'] as int,
        name: json['name'] as String,
        address: json['address'] as String?,
        district: json['district'] as String?,
        type: json['type'] as String?,
        latitude: (json['latitude'] as num?)?.toDouble(),
        longitude: (json['longitude'] as num?)?.toDouble(),
      );
}

/// The four stages of a sample's journey, in order.
enum Stage {
  collectFromPoint('COLLECT_FROM_POINT', 'Collect from point'),
  submitToLab('SUBMIT_TO_LAB', 'Submit to lab'),
  collectReportFromLab('COLLECT_REPORT_FROM_LAB', 'Collect report from lab'),
  submitReportToPoint('SUBMIT_REPORT_TO_POINT', 'Deliver report');

  const Stage(this.wire, this.label);
  final String wire;
  final String label;

  static Stage fromWire(String v) =>
      Stage.values.firstWhere((s) => s.wire == v, orElse: () => Stage.collectFromPoint);
}

class SampleLeg {
  SampleLeg({
    required this.id,
    required this.stage,
    required this.occurredAt,
    this.odometerKm,
    this.temperatureC,
    this.locationCheck,
    this.distanceM,
    this.geofenceOverridden = false,
    this.ackName,
    this.odometerPhotoKey,
    this.boxPhotoKey,
    this.ackSignatureKey,
  });

  final String id;
  final Stage stage;
  final DateTime occurredAt;
  final int? odometerKm;
  final double? temperatureC;
  final String? locationCheck;
  final int? distanceM;
  final bool geofenceOverridden;
  final String? ackName;
  final String? odometerPhotoKey;
  final String? boxPhotoKey;
  final String? ackSignatureKey;

  bool get verified => locationCheck == 'VERIFIED';

  factory SampleLeg.fromJson(Map<String, dynamic> json) => SampleLeg(
        id: json['id'] as String,
        stage: Stage.fromWire(json['stage'] as String),
        occurredAt: DateTime.parse(json['occurredAt'] as String),
        odometerKm: json['odometerKm'] as int?,
        temperatureC: json['temperatureC'] == null
            ? null
            : double.tryParse('${json['temperatureC']}'),
        locationCheck: json['locationCheck'] as String?,
        distanceM: json['distanceM'] as int?,
        geofenceOverridden: json['geofenceOverridden'] as bool? ?? false,
        ackName: json['ackName'] as String?,
        odometerPhotoKey: json['odometerPhotoKey'] as String?,
        boxPhotoKey: json['boxPhotoKey'] as String?,
        ackSignatureKey: json['ackSignatureKey'] as String?,
      );
}

class Sample {
  Sample({
    required this.id,
    required this.qrCode,
    required this.status,
    required this.legs,
    this.nikshayId,
    this.patientName,
    this.collectionPoint,
    this.lab,
    this.district,
    this.gpsDistanceM,
    this.specimenName,
    this.testTypeName,
  });

  final String id;
  final String qrCode;
  final String status;
  final List<SampleLeg> legs;
  final String? nikshayId;
  final String? patientName;
  final Site? collectionPoint;
  final Site? lab;
  final String? district;
  final int? gpsDistanceM;
  final String? specimenName;
  final String? testTypeName;

  bool hasStage(Stage s) => legs.any((l) => l.stage == s);

  /// The next stage this sample is waiting for, or null when finished.
  Stage? get nextStage {
    for (final s in Stage.values) {
      if (!hasStage(s)) return s;
    }
    return null;
  }

  String get statusLabel => switch (status) {
        'COLLECTED' => 'Collected — take to lab',
        'AT_LAB' => 'At lab — awaiting report',
        'REPORT_COLLECTED' => 'Report collected — deliver it',
        'COMPLETED' => 'Completed',
        _ => status,
      };

  factory Sample.fromJson(Map<String, dynamic> json) => Sample(
        id: json['id'] as String,
        qrCode: json['qrCode'] as String,
        status: json['status'] as String,
        nikshayId: json['nikshayId'] as String?,
        patientName: json['patientName'] as String?,
        district: json['district'] as String?,
        gpsDistanceM: json['gpsDistanceM'] as int?,
        specimenName:
            (json['specimen'] as Map<String, dynamic>?)?['name'] as String?,
        testTypeName:
            (json['testType'] as Map<String, dynamic>?)?['name'] as String?,
        collectionPoint: json['collectionPoint'] == null
            ? null
            : Site.fromJson(json['collectionPoint'] as Map<String, dynamic>),
        lab: json['lab'] == null
            ? null
            : Site.fromJson(json['lab'] as Map<String, dynamic>),
        legs: ((json['legs'] as List?) ?? [])
            .map((l) => SampleLeg.fromJson(l as Map<String, dynamic>))
            .toList(),
      );
}

class QueueCounts {
  QueueCounts({
    required this.toSubmitToLab,
    required this.awaitingReport,
    required this.reportsToDeliver,
    required this.completed,
  });

  final int toSubmitToLab;
  final int awaitingReport;
  final int reportsToDeliver;
  final int completed;

  factory QueueCounts.fromJson(Map<String, dynamic> json) => QueueCounts(
        toSubmitToLab: json['toSubmitToLab'] as int? ?? 0,
        awaitingReport: json['awaitingReport'] as int? ?? 0,
        reportsToDeliver: json['reportsToDeliver'] as int? ?? 0,
        completed: json['completed'] as int? ?? 0,
      );
}

class NamedOption {
  NamedOption({required this.id, required this.name});
  final int id;
  final String name;

  factory NamedOption.fromJson(Map<String, dynamic> json) =>
      NamedOption(id: json['id'] as int, name: json['name'] as String);
}

class ArrivalResult {
  ArrivalResult({
    required this.check,
    required this.message,
    required this.withinRange,
    this.distanceM,
    this.siteHasLocation = false,
  });

  final String check;
  final String message;
  final bool withinRange;
  final int? distanceM;
  final bool siteHasLocation;

  factory ArrivalResult.fromJson(Map<String, dynamic> json) => ArrivalResult(
        check: json['check'] as String? ?? 'NO_LOCATION',
        message: json['message'] as String? ?? '',
        withinRange: json['withinRange'] as bool? ?? false,
        distanceM: json['distanceM'] as int?,
        siteHasLocation: json['siteHasLocation'] as bool? ?? false,
      );
}

class Paginated<T> {
  Paginated({required this.items, required this.total, required this.pages});
  final List<T> items;
  final int total;
  final int pages;

  factory Paginated.fromJson(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic>) parse,
  ) =>
      Paginated(
        items: ((json['items'] as List?) ?? [])
            .map((e) => parse(e as Map<String, dynamic>))
            .toList(),
        total: json['total'] as int? ?? 0,
        pages: json['pages'] as int? ?? 1,
      );
}
