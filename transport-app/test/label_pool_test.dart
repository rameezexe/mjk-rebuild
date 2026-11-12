import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/core/label_pool.dart';
import 'package:mjk_transport/core/qr_label.dart';

void main() {
  // The exact shape LabelSeriesService.pool() returns.
  Map<String, dynamic> response() => {
        'cityCode': 'MUM',
        'updatedAt': '2026-09-29T06:00:00.000Z',
        'serials': [
          {'serial': '0001-ETBIC-MUM/2026', 'used': false},
          {'serial': '0002-ETBIC-MUM/2026', 'used': true},
        ],
      };

  test('parses the server payload into issued and used sets', () {
    final p = LabelPool.fromJson(response());
    expect(p.cityCode, 'MUM');
    expect(p.serials.length, 2);
    expect(p.knows('0001-ETBIC-MUM/2026'), isTrue);
    expect(p.knows('0002-ETBIC-MUM/2026'), isTrue);
    expect(p.isUsed('0001-ETBIC-MUM/2026'), isFalse);
    expect(p.isUsed('0002-ETBIC-MUM/2026'), isTrue);
    expect(p.updatedAt, isNotNull);
  });

  test('an unissued serial is not known', () {
    final p = LabelPool.fromJson(response());
    expect(p.knows('0850-ETBIC-MUM/2026'), isFalse);
  });

  test('a scanned tube resolves to a serial the pool can judge', () {
    final p = LabelPool.fromJson(response());
    // What the scan screen does: parse the tube, check the serial.
    final tube = parseEtbic('0002-ETBIC-MUM/TS3/2026')!;
    expect(tube.serial, '0002-ETBIC-MUM/2026');
    expect(p.knows(tube.serial), isTrue);
    expect(p.isUsed(tube.serial), isTrue);
  });

  test('survives an empty or missing serial list', () {
    expect(LabelPool.fromJson({'cityCode': 'DEL', 'serials': []}).serials,
        isEmpty);
    expect(LabelPool.fromJson({'cityCode': 'DEL'}).serials, isEmpty);
  });

  test('tolerates an unparseable updatedAt rather than throwing', () {
    final p = LabelPool.fromJson({
      'cityCode': 'CHN',
      'updatedAt': 'not a date',
      'serials': [
        {'serial': '0001-ETBIC-CHN/2026', 'used': false}
      ],
    });
    expect(p.updatedAt, isNull);
    expect(p.knows('0001-ETBIC-CHN/2026'), isTrue);
  });

  test('issuedCityCodes covers every city with a name', () {
    expect(issuedCityCodes.toSet(), {'MUM', 'DEL', 'CHN'});
    for (final c in issuedCityCodes) {
      expect(cityNameFor(c), isNotNull, reason: c);
    }
  });

  group('per-tube flags (BUG-10)', () {
    // A patient with stool collected still has swabs to give: the serial is
    // in use, the swab is not taken.
    Map<String, dynamic> perTube() => {
          'cityCode': 'MUM',
          'serials': [
            {
              'serial': '0002-ETBIC-MUM/2026',
              'used': true,
              'takenCodes': ['0002-ETBIC-MUM/ST-1/2026'],
            },
          ],
        };

    test('tells a collected tube from the rest of its sheet', () {
      final p = LabelPool.fromJson(perTube());
      expect(p.isUsed('0002-ETBIC-MUM/2026'), isTrue);
      expect(p.isTaken('0002-ETBIC-MUM/ST-1/2026'), isTrue);
      expect(p.isTaken('0002-ETBIC-MUM/TS1/2026'), isFalse);
    });

    test('a pool cached before per-tube flags still answers per serial', () {
      final p = LabelPool.fromJson(response());
      expect(p.takenCodes, isEmpty);
      expect(p.isTaken('0002-ETBIC-MUM/TS3/2026'), isFalse);
      expect(p.isUsed('0002-ETBIC-MUM/2026'), isTrue);
    });
  });
}

