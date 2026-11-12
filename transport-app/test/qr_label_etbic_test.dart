import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/core/qr_label.dart';

void main() {
  group('parseEtbic', () {
    test('derives serial and specimen from each printed suffix', () {
      const expected = {
        'ST-1': 'STOOL_1',
        'ST-2': 'STOOL_2',
        'ST-3': 'STOOL_3',
        'ST-4': 'STOOL_4',
        // Retired, but still on tubes collected before CHG-1.
        'ST': 'STOOL',
        'TS1': 'SWAB_1',
        'TS2': 'SWAB_2',
        'TS3': 'SWAB_3',
        'TS4': 'SWAB_4',
        'SPUTUM-GA-GL': 'SPUTUM',
      };
      for (final e in expected.entries) {
        final l = parseEtbic('0001-ETBIC-MUM/${e.key}/2026')!;
        expect(l.specimenKind, e.value);
        expect(l.serial, '0001-ETBIC-MUM/2026');
        expect(l.cityCode, 'MUM');
        expect(l.year, 2026);
      }
    });

    test('normalises case, as the printed Sputum-GA-GL label requires', () {
      final l = parseEtbic('  0001-etbic-mum/sputum-ga-gl/2026 ')!;
      expect(l.code, '0001-ETBIC-MUM/SPUTUM-GA-GL/2026');
      expect(l.specimenKind, 'SPUTUM');
    });

    test('rejects malformed codes rather than repairing them', () {
      for (final bad in [
        '12345-ETBIC-MUM/ST/2026',   // 5-digit serial
        '0001-ETBIC-MUM/ST/20267',   // 5-digit year
        '0001-ETBIC-MU/ST/2026',     // short city
        '0001-ETBIC-MUM/TS5/2026',   // no such tube
        '0001-ETBIC-MUM/ST-5/2026',  // no such stool
        '0001-ETBIC-MUM/ST1/2026',   // stool takes a hyphen, unlike TS1
        '0001-ETBIC-MUM/2026',       // serial, not a tube
        'MJK-7QF3K9XB-M',            // other format
        'random qr payload',
      ]) {
        expect(parseEtbic(bad), isNull, reason: bad);
        expect(isEtbicLabel(bad), isFalse, reason: bad);
      }
    });
  });

  test('stool tubes share the stool mark, legacy one included', () {
    for (final k in ['STOOL', 'STOOL_1', 'STOOL_2', 'STOOL_3', 'STOOL_4']) {
      expect(groupForSpecimen(k), TubeGroup.stool, reason: k);
    }
  });

  test('specimenName and the legacy stool', () {
    expect(specimenName('STOOL_3'), 'Stool 3');
    expect(specimenName('SWAB_2'), 'Swab 2');
    expect(specimenName('STOOL'), 'Stool');
    expect(normaliseSpecimenKind('STOOL'), 'STOOL_1');
    expect(normaliseSpecimenKind('SWAB_1'), 'SWAB_1');
  });

  test('isEtbicSerial accepts only the serial form', () {
    expect(isEtbicSerial('0001-ETBIC-MUM/2026'), isTrue);
    expect(isEtbicSerial('0001-ETBIC-MUM/ST/2026'), isFalse);
  });

  test('sameSerial catches two patients in one scan set', () {
    final a = parseEtbic('0001-ETBIC-MUM/ST/2026')!;
    final b = parseEtbic('0001-ETBIC-MUM/TS1/2026')!;
    final other = parseEtbic('0002-ETBIC-MUM/ST/2026')!;
    expect(sameSerial([a, b]), isTrue);
    expect(sameSerial([a, other]), isFalse);
    expect(sameSerial([]), isFalse);
  });

  test('isSampleLabel accepts both formats and nothing else', () {
    expect(isSampleLabel('0001-ETBIC-MUM/ST/2026'), isTrue);
    expect(isSampleLabel('MJK-7QF3K9XB-M'), isTrue);
    expect(isSampleLabel('MJK-7QF3K9XB-A'), isFalse); // bad checksum
    expect(isSampleLabel('4901234567894'), isFalse);  // a barcode
  });

  test('cityNameFor maps the issued cities, tolerates the rest', () {
    expect(cityNameFor('MUM'), 'Mumbai');
    expect(cityNameFor('DEL'), 'Delhi');
    expect(cityNameFor('CHN'), 'Chennai');
    expect(cityNameFor('BLR'), isNull);
  });

  group('specimens derived from a scanned set', () {
    // Mirrors what the form screen does with draft.labelCodes.
    List<String> kinds(List<String> codes) => codes
        .map(parseEtbic)
        .whereType<EtbicLabel>()
        .map((l) => l.specimenKind)
        .toSet()
        .toList();

    test('each swab stays distinct', () {
      expect(
        kinds([
          '0001-ETBIC-MUM/TS1/2026',
          '0001-ETBIC-MUM/TS2/2026',
          '0001-ETBIC-MUM/ST/2026',
        ]),
        ['SWAB_1', 'SWAB_2', 'STOOL'],
      );
    });

    test('a repeated tube collapses to one specimen', () {
      expect(kinds(['0001-ETBIC-MUM/ST/2026', '0001-ETBIC-MUM/ST/2026']),
          ['STOOL']);
    });

    test('the combined sputum label yields a single SPUTUM', () {
      expect(kinds(['0001-ETBIC-MUM/SPUTUM-GA-GL/2026']), ['SPUTUM']);
    });

    test('all nine tubes give nine specimens', () {
      expect(
        kinds([
          '0001-ETBIC-MUM/ST-1/2026',
          '0001-ETBIC-MUM/ST-2/2026',
          '0001-ETBIC-MUM/ST-3/2026',
          '0001-ETBIC-MUM/ST-4/2026',
          '0001-ETBIC-MUM/TS1/2026',
          '0001-ETBIC-MUM/TS2/2026',
          '0001-ETBIC-MUM/TS3/2026',
          '0001-ETBIC-MUM/TS4/2026',
          '0001-ETBIC-MUM/SPUTUM-GA-GL/2026',
        ]).length,
        9,
      );
    });
  });

  test('only the single ST sticker is retired (BUG-10)', () {
    // Still parsed: collected tubes carry it and are scanned to open records.
    final old = parseEtbic('0001-ETBIC-MUM/ST/2026')!;
    expect(isRetiredTube(old), isTrue);
    for (final code in [
      '0001-ETBIC-MUM/ST-1/2026',
      '0001-ETBIC-MUM/ST-4/2026',
      '0001-ETBIC-MUM/TS1/2026',
      '0001-ETBIC-MUM/SPUTUM-GA-GL/2026',
    ]) {
      expect(isRetiredTube(parseEtbic(code)!), isFalse, reason: code);
    }
  });
}

