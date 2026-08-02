/// Mirrors the API's response shapes. Fields are nullable wherever the backend
/// allows null — the Nikshay import leaves plenty of gaps.
library;

class CurrentUser {
  CurrentUser({
    required this.id,
    required this.email,
    required this.role,
    this.name,
    this.regions = const [],
  });

  final String id;
  final String email;
  final String role;
  final String? name;

  /// The user's OWN assigned regions — this is what scopes their patient list,
  /// so it must not be confused with the full region list from /regions.
  final List<String> regions;

  bool get isAdmin => role == 'ADMIN';

  factory CurrentUser.fromJson(Map<String, dynamic> json, {String? name}) =>
      CurrentUser(
        id: json['id'] as String,
        email: json['email'] as String,
        role: json['role'] as String,
        name: name ?? json['name'] as String?,
        regions: ((json['regions'] as List?) ?? [])
            .map((r) => (r as Map<String, dynamic>)['name'] as String)
            .toList(),
      );
}

class PatientSummary {
  PatientSummary({
    required this.nikshayId,
    this.name,
    this.phone,
    this.district,
    this.status,
    this.documentCount = 0,
  });

  final String nikshayId;
  final String? name;
  final String? phone;
  final String? district;
  final String? status;
  final int documentCount;

  bool get isMissing => status?.toLowerCase() == 'missing';

  factory PatientSummary.fromJson(Map<String, dynamic> json) => PatientSummary(
        nikshayId: json['nikshayId'] as String,
        name: json['name'] as String?,
        phone: json['phone'] as String?,
        district: json['district'] as String?,
        status: json['status'] as String?,
        documentCount:
            (json['_count'] as Map<String, dynamic>?)?['documents'] as int? ?? 0,
      );
}

class PatientDocument {
  PatientDocument({
    required this.id,
    required this.fileType,
    required this.createdAt,
    this.typeName,
    this.uploaderName,
  });

  final String id;
  final String fileType;
  final DateTime createdAt;
  final String? typeName;
  final String? uploaderName;

  bool get isImage => fileType == 'IMAGE';

  factory PatientDocument.fromJson(Map<String, dynamic> json) =>
      PatientDocument(
        id: json['id'] as String,
        fileType: json['fileType'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        typeName: (json['type'] as Map<String, dynamic>?)?['name'] as String?,
        uploaderName:
            (json['uploader'] as Map<String, dynamic>?)?['name'] as String?,
      );
}

class PatientDetail {
  PatientDetail({
    required this.nikshayId,
    required this.documents,
    required this.visits,
    this.name,
    this.phone,
    this.district,
    this.status,
    this.patientStatus,
    this.facilityPhi,
    this.diagnosisDate,
    this.dbt,
    this.dm,
    this.hiv,
    this.udst,
    this.contactTracing,
  });

  final String nikshayId;
  final String? name;
  final String? phone;
  final String? district;
  final String? status;
  final String? patientStatus;
  final String? facilityPhi;
  final DateTime? diagnosisDate;
  final String? dbt;
  final String? dm;
  final String? hiv;
  final String? udst;
  final String? contactTracing;
  final List<PatientDocument> documents;
  final List<VisitSummary> visits;

  /// The five Nikshay follow-up fields, in the order the programme uses them.
  List<({String label, String? value})> get followUps => [
        (label: 'DBT', value: dbt),
        (label: 'Diabetes', value: dm),
        (label: 'HIV', value: hiv),
        (label: 'UDST', value: udst),
        (label: 'Contact tracing', value: contactTracing),
      ];

  factory PatientDetail.fromJson(Map<String, dynamic> json) => PatientDetail(
        nikshayId: json['nikshayId'] as String,
        name: json['name'] as String?,
        phone: json['phone'] as String?,
        district: json['district'] as String?,
        status: json['status'] as String?,
        patientStatus: json['patientStatus'] as String?,
        facilityPhi: json['facilityPhi'] as String?,
        diagnosisDate: json['diagnosisDate'] == null
            ? null
            : DateTime.parse(json['diagnosisDate'] as String),
        dbt: json['dbt'] as String?,
        dm: json['dm'] as String?,
        hiv: json['hiv'] as String?,
        udst: json['udst'] as String?,
        contactTracing: json['contactTracing'] as String?,
        documents: ((json['documents'] as List?) ?? [])
            .map((d) => PatientDocument.fromJson(d as Map<String, dynamic>))
            .toList(),
        visits: ((json['visits'] as List?) ?? [])
            .map((v) => VisitSummary.fromJson(v as Map<String, dynamic>))
            .toList(),
      );
}

class VisitSummary {
  VisitSummary({
    required this.id,
    required this.visitedAt,
    required this.isVisited,
    required this.isPresent,
    this.doctorName,
    this.reason,
    this.facilityName,
    this.staffName,
    this.imageCount = 0,
    this.imageIds = const [],
    this.patientIds = const [],
  });

  final String id;
  final DateTime visitedAt;
  final bool isVisited;
  final bool isPresent;
  final String? doctorName;
  final String? reason;
  final String? facilityName;
  final String? staffName;
  final int imageCount;
  final List<int> imageIds;
  final List<String> patientIds;

  factory VisitSummary.fromJson(Map<String, dynamic> json) {
    final images = (json['images'] as List?) ?? [];
    return VisitSummary(
      id: json['id'] as String,
      visitedAt: DateTime.parse(json['visitedAt'] as String),
      isVisited: json['isVisited'] as bool? ?? false,
      isPresent: json['isPresent'] as bool? ?? false,
      doctorName: json['doctorName'] as String?,
      reason: json['reason'] as String?,
      facilityName:
          (json['facility'] as Map<String, dynamic>?)?['name'] as String?,
      staffName: (json['staff'] as Map<String, dynamic>?)?['name'] as String?,
      imageCount: images.length,
      imageIds:
          images.map((i) => (i as Map<String, dynamic>)['id'] as int).toList(),
      patientIds: ((json['patients'] as List?) ?? [])
          .map((p) => (p as Map<String, dynamic>)['nikshayId'] as String)
          .toList(),
    );
  }
}

class Facility {
  Facility({required this.hfid, required this.name, this.district});

  final int hfid;
  final String name;
  final String? district;

  factory Facility.fromJson(Map<String, dynamic> json) => Facility(
        hfid: json['hfid'] as int,
        name: json['name'] as String,
        district: json['district'] as String?,
      );
}

class TaskItem {
  TaskItem({
    required this.id,
    required this.name,
    required this.isDone,
    this.description,
    this.dueDate,
  });

  final String id;
  final String name;
  final bool isDone;
  final String? description;
  final DateTime? dueDate;

  bool get isOverdue =>
      !isDone &&
      dueDate != null &&
      dueDate!.isBefore(DateTime.now().subtract(const Duration(days: 1)));

  factory TaskItem.fromJson(Map<String, dynamic> json) => TaskItem(
        id: json['id'] as String,
        name: json['name'] as String,
        isDone: json['isDone'] as bool? ?? false,
        description: json['description'] as String?,
        dueDate: json['dueDate'] == null
            ? null
            : DateTime.parse(json['dueDate'] as String),
      );
}

class DocumentType {
  DocumentType({required this.id, required this.name});

  final int id;
  final String name;

  factory DocumentType.fromJson(Map<String, dynamic> json) => DocumentType(
        id: json['id'] as int,
        name: json['name'] as String,
      );
}

class Paginated<T> {
  Paginated({
    required this.items,
    required this.total,
    required this.page,
    required this.pages,
  });

  final List<T> items;
  final int total;
  final int page;
  final int pages;

  bool get hasMore => page < pages;

  factory Paginated.fromJson(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic>) parse,
  ) =>
      Paginated(
        items: ((json['items'] as List?) ?? [])
            .map((e) => parse(e as Map<String, dynamic>))
            .toList(),
        total: json['total'] as int? ?? 0,
        page: json['page'] as int? ?? 1,
        pages: json['pages'] as int? ?? 1,
      );
}
