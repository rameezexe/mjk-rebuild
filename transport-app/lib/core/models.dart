/// Response shapes from the transport API.
library;

import 'qr_label.dart';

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
    this.state,
    this.district,
    this.tbUnitName,
    this.hub,
    this.type,
    this.latitude,
    this.longitude,
  });

  final int hfid;
  final String name;
  final String? address;
  /// Programme geography, widest first: state › district › TB unit › hub.
  final String? state;
  final String? district;
  final String? tbUnitName;
  final String? hub;
  final String? type;
  final double? latitude;
  final double? longitude;

  bool get isLab => type == 'PVTLAB';

  /// "Mumbai · Dadar TU · Hub 2" — whichever levels are on file, widest first.
  String get geography =>
      [state, district, tbUnitName, hub].whereType<String>().join(' · ');
  bool get hasLocation => latitude != null && longitude != null;

  factory Site.fromJson(Map<String, dynamic> json) => Site(
        hfid: json['hfid'] as int,
        name: json['name'] as String,
        address: json['address'] as String?,
        state: json['state'] as String?,
        district: json['district'] as String?,
        tbUnitName: json['tbUnitName'] as String?,
        hub: json['hub'] as String?,
        type: json['type'] as String?,
        latitude: (json['latitude'] as num?)?.toDouble(),
        longitude: (json['longitude'] as num?)?.toDouble(),
      );
}

/// The two stages of a sample's journey, in order.
///
/// Labels are verb phrases on purpose. The progress list shows an empty circle
/// for a stage that has not happened yet, and "Sample Collection Progress
/// Completed" — tried briefly — read as a status, so an unticked circle beside
/// the word "Completed" looked like a bug rather than an outstanding step.
enum Stage {
  collectFromPoint('COLLECT_FROM_POINT', 'Collect from point'),
  submitToLab('SUBMIT_TO_LAB', 'Submit to lab');

  const Stage(this.wire, this.label);
  final String wire;
  final String label;

  static Stage fromWire(String v) =>
      Stage.values.firstWhere((s) => s.wire == v, orElse: () => Stage.collectFromPoint);
}

/// One pre-printed NGO tube this patient has given, and the trip it came on.
///
/// A patient's sheet holds nine; they are not all filled on one visit. This is
/// what lets the app offer the tubes still unused instead of treating a patient
/// with one tube gone as finished.
class SampleTube {
  SampleTube({
    required this.code,
    required this.specimenKind,
    this.round,
    this.collectedByName,
  });

  final String code;

  /// STOOL_1..STOOL_4 | SWAB_1..SWAB_4 | SPUTUM, or legacy STOOL.
  final String specimenKind;

  /// The trip that collected it. Null only on a server that predates rounds.
  final int? round;

  /// Who collected it — not always the rider who created the sample.
  final String? collectedByName;

  factory SampleTube.fromJson(Map<String, dynamic> json) => SampleTube(
        code: json['code'] as String,
        specimenKind: json['specimenKind'] as String,
        round: json['round'] as int?,
        collectedByName:
            (json['claimedBy'] as Map<String, dynamic>?)?['name'] as String?,
      );
}

/// A tube of this patient collected **again** -- the lab rejected it, it
/// leaked. An admin asks for it; a rider collects it on a new trip with no new
/// sticker, by picking it from the patient's record.
class TubeRepeat {
  TubeRepeat({
    required this.id,
    required this.labelCode,
    required this.specimenKind,
    this.note,
    this.round,
    this.collectedByName,
  });

  final String id;

  /// The tube being collected again -- one this patient already gave.
  final String labelCode;
  final String specimenKind;

  /// Optional note from the admin.
  final String? note;

  /// The trip that collected it again; null while still to collect.
  final int? round;
  final String? collectedByName;

  bool get pending => round == null;

  factory TubeRepeat.fromJson(Map<String, dynamic> json) => TubeRepeat(
        id: json['id'] as String,
        labelCode: json['labelCode'] as String,
        specimenKind: (json['label'] as Map<String, dynamic>?)?['specimenKind']
                as String? ??
            json['specimenKind'] as String? ??
            '',
        note: json['note'] as String?,
        round: json['round'] as int?,
        collectedByName:
            (json['collectedBy'] as Map<String, dynamic>?)?['name'] as String?,
      );
}

class SampleLeg {
  SampleLeg({
    required this.id,
    required this.stage,
    required this.occurredAt,
    this.round = 1,
    this.temperatureC,
    this.locationCheck,
    this.distanceM,
    this.geofenceOverridden = false,
    this.ackName,
    this.boxPhotoKey,
    this.samplePhotoKey,
    this.ackSignatureKey,
    this.annexurePhotoKeys = const [],
  });

  final String id;
  final Stage stage;
  final DateTime occurredAt;
  /// Which collection trip this leg belongs to. Defaults to 1 so legs from a
  /// server that predates rounds still parse.
  final int round;
  final double? temperatureC;
  final String? locationCheck;
  final int? distanceM;
  final bool geofenceOverridden;
  final String? ackName;
  final String? boxPhotoKey;
  final String? samplePhotoKey;
  final String? ackSignatureKey;

  /// The patient's Annexure signed on this visit, page by page. Only a
  /// collection leg carries any.
  final List<String> annexurePhotoKeys;

  bool get verified => locationCheck == 'VERIFIED';

  /// The location badge, read from the server's verdict the way the admin
  /// panel reads it. Not from [geofenceOverridden]: every collection sends
  /// that, because a house has no site to measure against, so keying on it
  /// showed every collection as Unverified however good its reading.
  String get locationLabel => !verified
      ? 'Unverified'
      : distanceM == null
          ? 'Location captured'
          : 'Verified';

  /// Evidence this stage required but the server does not have: `box` and/or
  /// `signature`, as the upload endpoint names them.
  ///
  /// Both are uploaded *after* the leg is recorded, so a dropped signal at the
  /// end of a save leaves the stage done and the evidence gone. A collection
  /// cannot be saved without a box photo or a signature, so either one missing
  /// there means the upload failed. At the lab only the signature is required;
  /// a missing box photo there may simply never have been taken.
  List<String> get missingEvidence => [
        if (stage == Stage.collectFromPoint && boxPhotoKey == null) 'box',
        if (ackSignatureKey == null) 'signature',
      ];

  factory SampleLeg.fromJson(Map<String, dynamic> json) => SampleLeg(
        id: json['id'] as String,
        stage: Stage.fromWire(json['stage'] as String),
        round: json['round'] as int? ?? 1,
        // The API sends UTC. Dart keeps the parsed value in UTC, so formatting
        // it straight would print times 5.5 h behind the phone's clock — the
        // browser's toLocaleString() converts for us, which is why the web
        // panel looked right and the app did not.
        occurredAt: DateTime.parse(json['occurredAt'] as String).toLocal(),
        temperatureC: json['temperatureC'] == null
            ? null
            : double.tryParse('${json['temperatureC']}'),
        locationCheck: json['locationCheck'] as String?,
        distanceM: json['distanceM'] as int?,
        geofenceOverridden: json['geofenceOverridden'] as bool? ?? false,
        ackName: json['ackName'] as String?,
        boxPhotoKey: json['boxPhotoKey'] as String?,
        samplePhotoKey: json['samplePhotoKey'] as String?,
        ackSignatureKey: json['ackSignatureKey'] as String?,
        annexurePhotoKeys: [
          for (final k in (json['annexurePhotoKeys'] as List? ?? const []))
            k as String,
        ],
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
    this.irlLabName,
    this.district,
    this.gpsDistanceM,
    this.formPhotoKey,
    this.formPhotoKeys = const [],
    this.annexurePhotoKey,
    this.specimenKinds = const [],
    this.specimenOther,
    this.currentRound = 1,
    this.tubes = const [],
    this.repeats = const [],
    this.fatherName,
    this.motherName,
    this.guardianName,
  });

  final String id;
  final String qrCode;
  final String status;
  final List<SampleLeg> legs;
  final String? nikshayId;
  final String? patientName;
  final Site? collectionPoint;
  /// Legacy Facility-based lab (old flow). New samples use [irlLabName].
  final Site? lab;
  /// The IRL the sample was handed to — set during submit-to-lab.
  final String? irlLabName;
  final String? district;
  final int? gpsDistanceM;
  final List<String> specimenKinds;
  final String? specimenOther;
  /// Paper TB specimen referral form — legacy single page.
  final String? formPhotoKey;
  /// The referral form photographed page by page (4–5 pages). Ordered as taken.
  final List<String> formPhotoKeys;
  /// The patient's signed Annexure — a separate document from the form above.
  /// LEGACY — the single page of a sample from before Nov 2026. Every visit
  /// now records its own, on its collection leg; see [latestAnnexureKeys].
  final String? annexurePhotoKey;

  /// Which collection trip this patient is on. 1 for every sample until a later
  /// visit claims more tubes from the same sheet.
  final int currentRound;

  /// The NGO tubes already collected, across every trip.
  final List<SampleTube> tubes;

  /// Tubes asked to be collected again, pending and collected.
  final List<TubeRepeat> repeats;

  /// Repeats still waiting for a rider.
  List<TubeRepeat> get pendingRepeats =>
      repeats.where((r) => r.pending).toList();

  /// A repeat is a new trip, so like [canCollectAnotherTube] it waits for the
  /// trip in progress to reach the lab.
  bool get canCollectRepeat =>
      isEtbicSerial(qrCode) && roundComplete && pendingRepeats.isNotEmpty;

  /// The family contacts recorded on the first visit. Carried here so a repeat
  /// collection can offer the same signers without asking the rider to type a
  /// name again in front of them.
  final String? fatherName;
  final String? motherName;
  final String? guardianName;

  /// Who may sign for a collection, as relation → name.
  Map<String, String> get signerOptions => {
        if (fatherName != null && fatherName!.isNotEmpty) 'Father': fatherName!,
        if (motherName != null && motherName!.isNotEmpty) 'Mother': motherName!,
        if (guardianName != null && guardianName!.isNotEmpty)
          'Guardian': guardianName!,
      };

  /// The legs of the trip in progress.
  ///
  /// Everything the rider's screen asks about the journey is about *this* trip.
  /// Earlier rounds are finished history: without this filter a patient whose
  /// stool was collected a fortnight ago would look like their swab had already
  /// been taken to the lab.
  List<SampleLeg> get currentLegs =>
      legs.where((l) => l.round == currentRound).toList();

  bool hasStage(Stage s) => currentLegs.any((l) => l.stage == s);

  /// The annexure pages of the most recent collection — the leg a new page is
  /// added to, chosen the way the server chooses it. Empty when no collection
  /// has been recorded yet.
  List<String> get latestAnnexureKeys =>
      _latestCollection?.annexurePhotoKeys ?? const [];

  SampleLeg? get _latestCollection {
    SampleLeg? latest;
    for (final l in legs) {
      if (l.stage != Stage.collectFromPoint) continue;
      if (latest == null || l.round > latest.round) latest = l;
    }
    return latest;
  }

  /// The annexure pages of every collection before the latest one, oldest
  /// first, leaving out visits that have none. Read-only history: new pages
  /// always go to the latest collection (see [latestAnnexureKeys]).
  List<SampleLeg> get earlierAnnexures {
    final latest = _latestCollection;
    return [
      for (final l in legs)
        if (l.stage == Stage.collectFromPoint &&
            !identical(l, latest) &&
            l.annexurePhotoKeys.isNotEmpty)
          l,
    ]..sort((a, b) => a.round.compareTo(b.round));
  }

  /// The next stage this sample is waiting for, or null when this trip is done.
  Stage? get nextStage {
    for (final s in Stage.values) {
      if (!hasStage(s)) return s;
    }
    return null;
  }

  /// True when the trip in progress is finished and the patient is simply on
  /// file — the state a repeat collection starts from.
  bool get roundComplete => nextStage == null;

  /// True when this trip has no collection recorded against it.
  ///
  /// The dead end: creating a sample and recording its collect leg are two
  /// calls, so an interruption between them leaves a sample unreachable from
  /// both ends — re-scanning lands on it, and the lab flow refuses it because
  /// the server enforces stage order. This is what offers the way back.
  bool get needsCollectionRecorded => nextStage == Stage.collectFromPoint;

  /// The tubes of this patient's sheet that have not been collected yet.
  ///
  /// Derived from the sheet's fixed nine rather than from anything the server
  /// sends per patient: the suffixes are known, so what is left is simply the
  /// nine minus what is claimed. A legacy `ST` tube counts as Stool 1.
  List<String> get remainingSpecimenKinds {
    const sheet = [
      'STOOL_1', 'STOOL_2', 'STOOL_3', 'STOOL_4', //
      'SWAB_1', 'SWAB_2', 'SWAB_3', 'SWAB_4', 'SPUTUM',
    ];
    final taken =
        tubes.map((t) => normaliseSpecimenKind(t.specimenKind)).toSet();
    return sheet.where((k) => !taken.contains(k)).toList();
  }

  /// The specimens actually being carried on the trip in progress.
  ///
  /// Not [specimenKinds], which is everything this patient has ever given. On a
  /// second trip the stool went to the lab a fortnight ago and is not in the
  /// rider's bag; asking them to tick it off at the lab would be asking about a
  /// tube they are not holding. Falls back to the full list for samples with no
  /// tube rows — legacy MJK collections, and anything recorded before rounds.
  List<String> get currentSpecimenKinds {
    if (tubes.isEmpty) return specimenKinds;
    final thisTrip = [
      ...tubes
          .where((t) => (t.round ?? 1) == currentRound)
          .map((t) => t.specimenKind),
      // A repeat collected on this trip is in the bag too, with no new label.
      ...repeats
          .where((r) => r.round == currentRound)
          .map((r) => r.specimenKind),
    ];
    return thisTrip.isEmpty ? specimenKinds : thisTrip;
  }

  /// Only the NGO series has a sheet to come back to; a legacy MJK sticker is
  /// one tube and nothing was printed alongside it.
  bool get canCollectAnotherTube =>
      isEtbicSerial(qrCode) && roundComplete && remainingSpecimenKinds.isNotEmpty;

  /// True while this trip's tubes are in a bag: collected, not yet handed over
  /// at the lab, with tubes left on the sheet.
  ///
  /// The state a rider is in when they saved the patient after one tube and
  /// only then reached for the rest. Those tubes join this trip
  /// (`POST samples/:id/tubes`) rather than opening a new one: same door, same
  /// box, same signature. The opposite of [canCollectAnotherTube], which waits
  /// for the trip to finish -- the two are never both true.
  ///
  /// Whether *this* rider holds the bag is not checked here: the app does not
  /// know who recorded a leg, and the server refuses anyone else with a message
  /// that says so.
  /// Whether these tubes are on this patient and the trip they were claimed on
  /// has its collection recorded -- i.e. the visit that scanned them is saved.
  ///
  /// What tells a leftover second-visit draft from an unfinished one. Only the
  /// draft's own tubes can answer it: they are claimed into exactly one round,
  /// so a later visit of the same patient never matches.
  bool hasRecordedCollectionOf(Iterable<String> codes) {
    if (codes.isEmpty) return false;
    final rounds = <int>{};
    for (final code in codes) {
      final tube = tubes.where((t) => t.code == code).firstOrNull;
      if (tube == null) return false;
      rounds.add(tube.round ?? 1);
    }
    return rounds.every((r) => legs.any(
        (l) => l.stage == Stage.collectFromPoint && l.round == r));
  }

  /// The repeat-visit counterpart of [hasRecordedCollectionOf]: these repeats
  /// are collected, and the trip that collected them has its collection leg.
  bool hasRecordedRepeatsOf(Iterable<String> repeatIds) {
    if (repeatIds.isEmpty) return false;
    for (final id in repeatIds) {
      final r = repeats.where((r) => r.id == id).firstOrNull;
      final round = r?.round;
      if (round == null) return false;
      if (!legs.any(
          (l) => l.stage == Stage.collectFromPoint && l.round == round)) {
        return false;
      }
    }
    return true;
  }

  bool get canAddTubeToCurrentTrip =>
      isEtbicSerial(qrCode) &&
      nextStage == Stage.submitToLab &&
      remainingSpecimenKinds.isNotEmpty;

  String get statusLabel => switch (status) {
        'COLLECTED' => 'Collected — take to lab',
        'COMPLETED' => 'Submitted to lab',
        // Legacy states from the old report round-trip; no new sample reaches them.
        'AT_LAB' => 'Submitted to lab',
        'REPORT_COLLECTED' => 'Submitted to lab',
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
        formPhotoKey: json['formPhotoKey'] as String?,
        formPhotoKeys: ((json['formPhotoKeys'] as List?) ?? [])
            .map((e) => e as String)
            .toList(),
        annexurePhotoKey: json['annexurePhotoKey'] as String?,
        specimenKinds: ((json['specimenKinds'] as List?) ?? [])
            .map((e) => e as String)
            .toList(),
        specimenOther: json['specimenOther'] as String?,
        currentRound: json['currentRound'] as int? ?? 1,
        fatherName: json['fatherName'] as String?,
        motherName: json['motherName'] as String?,
        guardianName: json['guardianName'] as String?,
        tubes: ((json['labels'] as List?) ?? [])
            .map((t) => SampleTube.fromJson(t as Map<String, dynamic>))
            .toList(),
        repeats: ((json['repeats'] as List?) ?? [])
            .map((r) => TubeRepeat.fromJson(r as Map<String, dynamic>))
            .toList(),
        collectionPoint: json['collectionPoint'] == null
            ? null
            : Site.fromJson(json['collectionPoint'] as Map<String, dynamic>),
        lab: json['lab'] == null
            ? null
            : Site.fromJson(json['lab'] as Map<String, dynamic>),
        irlLabName:
            (json['irlLab'] as Map<String, dynamic>?)?['name'] as String?,
        legs: ((json['legs'] as List?) ?? [])
            .map((l) => SampleLeg.fromJson(l as Map<String, dynamic>))
            .toList(),
      );
}

/// One patient with repeats waiting, for the home screen's list. Grouped from
/// `GET /transport/repeats`, which sends one row per repeat.
class PatientRepeats {
  PatientRepeats({
    required this.sampleId,
    required this.qrCode,
    required this.specimenKinds,
    this.patientName,
    this.city,
  });

  final String sampleId;
  final String qrCode;
  final String? patientName;
  final String? city;
  final List<String> specimenKinds;

  /// Oldest request first, as the server sends them.
  static List<PatientRepeats> fromRows(List<dynamic> rows) {
    final byId = <String, PatientRepeats>{};
    for (final r in rows.cast<Map<String, dynamic>>()) {
      final id = r['sampleId'] as String;
      (byId[id] ??= PatientRepeats(
        sampleId: id,
        qrCode: r['qrCode'] as String,
        patientName: r['patientName'] as String?,
        city: r['city'] as String?,
        specimenKinds: [],
      ))
          .specimenKinds
          .add(r['specimenKind'] as String);
    }
    return byId.values.toList();
  }
}

class QueueCounts {
  QueueCounts({
    required this.toSubmitToLab,
    required this.awaitingReport,
    required this.reportsToDeliver,
    required this.completed,
    this.pending = const [],
    this.today,
    this.samplesInBag,
    this.samplesCollectedToday,
  });

  final int toSubmitToLab;

  /// Tubes -- the NGO's "samples" -- still not at the lab, and tubes this rider
  /// collected today (Indian date). Null on a server from before Dec 2026,
  /// which counts only patients.
  final int? samplesInBag;
  final int? samplesCollectedToday;
  final int awaitingReport;
  final int reportsToDeliver;
  final int completed;

  /// The oldest few samples still in the bag, oldest first.
  final List<PendingSample> pending;

  /// Today's totals, or null on an older server that does not send them.
  final TodaysRun? today;

  factory QueueCounts.fromJson(Map<String, dynamic> json) => QueueCounts(
        toSubmitToLab: json['toSubmitToLab'] as int? ?? 0,
        awaitingReport: json['awaitingReport'] as int? ?? 0,
        reportsToDeliver: json['reportsToDeliver'] as int? ?? 0,
        completed: json['completed'] as int? ?? 0,
        pending: ((json['pending'] as List?) ?? [])
            .map((p) => PendingSample.fromJson(p as Map<String, dynamic>))
            .toList(),
        today: json['today'] == null
            ? null
            : TodaysRun.fromJson(json['today'] as Map<String, dynamic>),
        samplesInBag: (json['samples'] as Map?)?['inBag'] as int?,
        samplesCollectedToday:
            (json['samples'] as Map?)?['collectedToday'] as int?,
      );
}

/// One sample the courier collected but has not handed over.
class PendingSample {
  PendingSample({
    required this.id,
    required this.qrCode,
    this.site,
    this.collectedAt,
  });

  final String id;
  final String qrCode;
  final String? site;
  final DateTime? collectedAt;

  /// "4 h", "20 min" — how long it has been in the bag.
  ///
  /// Hours are rounded, not cut: 14 h 55 min used to read "14 h", which a
  /// rider counting from the clock saw as an hour behind (C14). Under three
  /// hours the minutes are kept, since they still matter.
  String? get heldFor => heldForAt(DateTime.now());

  String? heldForAt(DateTime now) {
    if (collectedAt == null) return null;
    final d = now.difference(collectedAt!);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min';
    if (d.inMinutes < 180) {
      final m = d.inMinutes % 60;
      return m == 0 ? '${d.inHours} h' : '${d.inHours} h $m min';
    }
    if (d.inHours < 24) return '${(d.inMinutes / 60).round()} h';
    return '${(d.inHours / 24).round()} d';
  }

  factory PendingSample.fromJson(Map<String, dynamic> json) => PendingSample(
        id: json['id'] as String,
        qrCode: json['qrCode'] as String,
        site: json['site'] as String?,
        collectedAt: json['collectedAt'] == null
            ? null
            : DateTime.parse(json['collectedAt'] as String).toLocal(),
      );
}

/// Everything the courier has done since midnight.
class TodaysRun {
  TodaysRun({
    required this.collected,
    required this.submitted,
    required this.kilometers,
    this.firstAt,
    this.lastAt,
  });

  final int collected;
  final int submitted;
  final int kilometers;
  final DateTime? firstAt;
  final DateTime? lastAt;

  bool get isEmpty => collected == 0 && submitted == 0 && kilometers == 0;

  factory TodaysRun.fromJson(Map<String, dynamic> json) => TodaysRun(
        collected: json['collected'] as int? ?? 0,
        submitted: json['submitted'] as int? ?? 0,
        kilometers: json['kilometers'] as int? ?? 0,
        firstAt: json['firstAt'] == null
            ? null
            : DateTime.parse(json['firstAt'] as String).toLocal(),
        lastAt: json['lastAt'] == null
            ? null
            : DateTime.parse(json['lastAt'] as String).toLocal(),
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

/// Programme geography cascade: city → TB district → treatment units + IRL labs.
class ProgrammeCity {
  ProgrammeCity({
    required this.id,
    required this.name,
    required this.districts,
    required this.labs,
  });
  final int id;
  final String name;
  final List<ProgrammeTbDistrict> districts;
  final List<IrlLabOption> labs;

  factory ProgrammeCity.fromJson(Map<String, dynamic> j) => ProgrammeCity(
        id: j['id'] as int,
        name: j['name'] as String,
        districts: ((j['districts'] as List?) ?? [])
            .map((d) => ProgrammeTbDistrict.fromJson(d as Map<String, dynamic>))
            .toList(),
        labs: ((j['labs'] as List?) ?? [])
            .map((l) => IrlLabOption(id: l['id'] as int, name: l['name'] as String))
            .toList(),
      );

  /// Round-trips through a draft. Written in the shape [fromJson] reads, so a
  /// restored city can seed the dropdown before the network answers — without
  /// which a resume with no signal hands the dropdown a value it has no item
  /// for, and that is an assertion failure, not a blank field.
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'districts': [for (final d in districts) d.toJson()],
        'labs': [for (final l in labs) {'id': l.id, 'name': l.name}],
      };
}

class ProgrammeTbDistrict {
  ProgrammeTbDistrict({required this.id, required this.name, required this.units});
  final int id;
  final String name;
  final List<String> units;

  factory ProgrammeTbDistrict.fromJson(Map<String, dynamic> j) =>
      ProgrammeTbDistrict(
        id: j['id'] as int,
        name: j['name'] as String,
        units: ((j['units'] as List?) ?? [])
            .map((u) => (u as Map<String, dynamic>)['name'] as String)
            .toList(),
      );

  /// Units go back as objects because that is how [fromJson] reads them.
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'units': [for (final u in units) {'name': u}],
      };
}

class IrlLabOption {
  const IrlLabOption({required this.id, required this.name});
  final int id;
  final String name;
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
