import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:mjk_transport/core/api_client.dart';
import 'package:mjk_transport/core/collect_draft.dart';
import 'package:mjk_transport/core/location.dart';
import 'package:mjk_transport/core/sample_saver.dart';

/// A collection takes two hours or more, and the reading taken when the
/// collect screen opened is far past the server's two-minute rule by the time
/// the rider taps Save -- so the leg was filed STALE and shown as Unverified.
/// The leg now carries a reading taken at Save.

class _LegApi extends ApiClient {
  Map<String, dynamic>? leg;

  @override
  Future<dynamic> post(String path, {Object? body}) async {
    if (path.endsWith('/legs')) leg = body as Map<String, dynamic>;
    return <String, dynamic>{};
  }

  @override
  Future<dynamic> uploadBytes(
    String path, {
    required List<UploadFile> files,
    String field = 'file',
    Map<String, String> fields = const {},
  }) async => <String, dynamic>{};
}

Fix _fix(double lat, Duration age) => Fix(
  latitude: lat,
  longitude: 72.8,
  accuracyM: 10,
  capturedAt: DateTime.now().subtract(age),
  isMocked: false,
);

CollectDraft _draft(Fix? fix) => CollectDraft(
  qrCode: '0001-ETBIC-MUM/2026',
  sampleId: 's-1',
  labelCodes: const ['0001-ETBIC-MUM/TS1/2026'],
  pickupKind: 'HOUSE',
  consentBy: 'SHARE_INDIA',
  formPages: const [],
  fix: fix,
);

Future<Map<String, dynamic>> _save(
  Fix? draftFix,
  Future<Fix> Function()? locate,
) async {
  final api = _LegApi();
  await SampleSaver(
    api: api,
    draft: _draft(draftFix),
    locate: locate,
  ).saveRound(
    annexure: const [],
    ackName: 'Ramesh',
    ackRelation: 'Father',
    signatureBytes: Uint8List.fromList([1]),
  );
  return api.leg!;
}

void main() {
  test('an old reading is replaced by one taken at Save', () async {
    final leg = await _save(
      _fix(19.0, const Duration(hours: 2)),
      () async => _fix(19.5, Duration.zero),
    );
    expect(leg['latitude'], 19.5);
  });

  test('a young reading is reused without asking GPS again', () async {
    var asked = false;
    final leg = await _save(_fix(19.0, const Duration(seconds: 30)), () async {
      asked = true;
      return _fix(19.5, Duration.zero);
    });
    expect(asked, isFalse);
    expect(leg['latitude'], 19.0);
  });

  test('when GPS fails the old reading is still sent', () async {
    final leg = await _save(
      _fix(19.0, const Duration(hours: 2)),
      () async => throw Exception('no signal'),
    );
    expect(leg['latitude'], 19.0);
  });

  test('a draft with no reading gets one at Save', () async {
    final leg = await _save(null, () async => _fix(19.5, Duration.zero));
    expect(leg['latitude'], 19.5);
  });

  test('no reading at all still saves, with no location', () async {
    final leg = await _save(null, () async => throw Exception('off'));
    expect(leg.containsKey('latitude'), isFalse);
  });
}
