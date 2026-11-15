/// Recognises the two sample-label formats: the NGO's pre-printed ETBIC series
/// and MJK's own `MJK-XXXXXXXX-C` stickers.
///
/// The same rule the API applies, repeated here so the app can reject a foreign
/// QR instantly — before the network, and while standing in a basement with no
/// signal. A courier pointing the scanner at a food packet or a parcel barcode
/// gets told so, instead of being walked into "Add sample details" for a code
/// that was never one of ours.
///
/// The code itself is deliberately meaningless: no patient name, no Nikshay id,
/// no link. Anyone scanning a sticker with an ordinary camera app sees the code
/// and learns nothing from it. Making a QR unreadable to other apps is not
/// possible — every camera decodes them — so the protection is that there is
/// nothing worth reading.
library;

/* ──────────────────────────── NGO ETBIC series ──────────────────────────── */

/// The printed suffixes, mapped onto the specimen vocabulary the app and
/// server already share. Kept in step with `api/src/transport/etbic-label.ts`.
const _specimenBySuffix = <String, String>{
  // Four stool tubes per patient since CHG-1, written with a hyphen unlike TS1.
  'ST-1': 'STOOL_1',
  'ST-2': 'STOOL_2',
  'ST-3': 'STOOL_3',
  'ST-4': 'STOOL_4',
  // The single stool label the sheet first carried. Retired: it survives only
  // on tubes already collected, so this serves patients' history.
  'ST': 'STOOL',
  'TS1': 'SWAB_1',
  'TS2': 'SWAB_2',
  'TS3': 'SWAB_3',
  'TS4': 'SWAB_4',
  // One printed label covers sputum, gastric aspiration and gastric lavage --
  // the NGO's legend groups the three. Which one arrived is not recoverable
  // from the code.
  'SPUTUM-GA-GL': 'SPUTUM',
};

/* ──────────────────────────── Handling groups ──────────────────────────── */

/// How the printed sticker marks this tube, so the screen can say the same.
///
/// Nine stickers that differ in one character of a 22-character code is how a
/// rider picks up the wrong tube. The sheet the admin panel prints marks each
/// one with a shape and a word instead; the scan list shows the same mark, so
/// the rider is matching a shape in their hand to a shape on screen rather than
/// proof-reading a code.
///
/// Both swab pairs share a mark on purpose: the pair is the unit a rider
/// handles, and which of the two a tube is stays printed on it in words. The
/// four stool tubes share one mark for the same reason.
///
/// Kept in step with `GROUPS` in
/// `admin-web/src/app/transport/labels/series-print.tsx`. If paper and screen
/// ever disagree about a shape, this feature is worse than not having it.
enum TubeGroup {
  stool('Stool'),
  swab12('Swab 1-2'),
  swab34('Swab 3-4'),
  sputum('Sputum / GA / GL');

  const TubeGroup(this.label);

  /// What the sticker's band says, cased for a screen rather than for print.
  final String label;
}

/// The group a specimen kind belongs to.
///
/// Null for a kind the NGO prints no label for — `OTHER`, and the legacy MJK
/// stickers, which identify a whole sample and so have no tube group at all.
TubeGroup? groupForSpecimen(String specimenKind) => switch (specimenKind) {
      'STOOL' ||
      'STOOL_1' ||
      'STOOL_2' ||
      'STOOL_3' ||
      'STOOL_4' =>
        TubeGroup.stool,
      'SWAB_1' || 'SWAB_2' => TubeGroup.swab12,
      'SWAB_3' || 'SWAB_4' => TubeGroup.swab34,
      'SPUTUM' => TubeGroup.sputum,
      _ => null,
    };

/// The legacy single stool counts as Stool 1. A patient whose `ST` tube was
/// collected before CHG-1 has `ST-2`..`ST-4` left and no `ST-1`; reading the
/// old tube as the first stool keeps what is left honest. Matches
/// `normaliseSpecimenKind` on the server.
String normaliseSpecimenKind(String kind) => kind == 'STOOL' ? 'STOOL_1' : kind;

/// `Stool 2`, `Swab 3`, `Sputum` — a specimen kind in words, for lists.
String specimenName(String kind) => switch (kind) {
      'STOOL' => 'Stool',
      'SPUTUM' => 'Sputum',
      'OTHER' => 'Other',
      final k when k.startsWith('STOOL_') => 'Stool ${k.substring(6)}',
      final k when k.startsWith('SWAB_') => 'Swab ${k.substring(5)}',
      final k => k,
    };

/// Specimen kinds in reading order -- stool, swab, sputum, other, each by
/// number -- however the server listed them (C11: "Stool 2, Stool 1, …").
List<String> sortedSpecimens(Iterable<String> kinds) =>
    kinds.toList()..sort(compareSpecimens);

int compareSpecimens(String a, String b) {
  int group(String k) => k.startsWith('STOOL')
      ? 0
      : k.startsWith('SWAB')
      ? 1
      : k == 'SPUTUM'
      ? 2
      : 3;
  int number(String k) => int.tryParse(k.split('_').last) ?? 0;
  final g = group(a).compareTo(group(b));
  return g != 0 ? g : number(a).compareTo(number(b));
}

/* ───────────────────────────── Code parsing ────────────────────────────── */

/// `0001-ETBIC-MUM/TS1/2026` — serial number, city, tube, year.
final _etbicPattern =
    RegExp(r'^(\d{4})-ETBIC-([A-Z]{3})/(ST-[1-4]|ST|TS[1-4]|SPUTUM-GA-GL)/(\d{4})$');

/// One scanned tube from the NGO series.
class EtbicLabel {
  const EtbicLabel({
    required this.code,
    required this.serial,
    required this.cityCode,
    required this.specimenKind,
    required this.year,
  });

  /// The full code as printed, normalised.
  final String code;

  /// The patient-level identity the set of nine tubes shares --
  /// `0001-ETBIC-MUM/2026`. This is what the server stores as `Sample.qrCode`.
  final String serial;
  final String cityCode;

  /// STOOL_1..STOOL_4 | SWAB_1..SWAB_4 | SPUTUM, or legacy STOOL
  final String specimenKind;
  final int year;
}

/// Parses a printed tube code, or null if it is not one of this series.
///
/// Shape only. Unlike an MJK code, an ETBIC code carries no checksum, so
/// parsing cleanly proves nothing about whether it was ever issued — that
/// answer lives in the label inventory the device caches per city.
EtbicLabel? parseEtbic(String code) {
  final m = _etbicPattern.firstMatch(normaliseLabel(code));
  if (m == null) return null;
  return EtbicLabel(
    code: m.group(0)!,
    serial: '${m.group(1)}-ETBIC-${m.group(2)}/${m.group(4)}',
    cityCode: m.group(2)!,
    specimenKind: _specimenBySuffix[m.group(3)]!,
    year: int.parse(m.group(4)!),
  );
}

bool isEtbicLabel(String code) => _etbicPattern.hasMatch(normaliseLabel(code));

/// The single `ST` stool sticker CHG-1 retired. Still parsed, because tubes
/// collected before then carry it and a rider may scan one to open the record;
/// never collected again, because the server deleted the unused ones and
/// refuses them at save (BUG-10). The scanner says so before the form.
bool isRetiredTube(EtbicLabel label) => label.specimenKind == 'STOOL';

/// What the rider is told when they scan one to collect it.
const retiredTubeMessage = 'This is an old stool sticker (ST) and is no longer '
    'used. Use a stool sticker from the new sheet, ST-1 to ST-4.';

/// `0001-ETBIC-MUM/2026` — the serial form, as stored on the sample.
final _serialPattern = RegExp(r'^\d{4}-ETBIC-[A-Z]{3}/\d{4}$');

bool isEtbicSerial(String code) =>
    _serialPattern.hasMatch(normaliseLabel(code));

/// Whether every scanned tube belongs to the same patient.
///
/// Mixing two patients' sets would file one child's results under another's
/// name, so this is checked here *and* on the server. On the device it is the
/// one that matters: it stops the rider before they have filled in a form.
bool sameSerial(Iterable<EtbicLabel> labels) =>
    labels.isNotEmpty && labels.every((l) => l.serial == labels.first.serial);

/// City segment to the programme city name the form sends.
///
/// An unknown segment is not an error — it means the NGO extended the series
/// and this map has not caught up, which must not stop a collection.
const _cityNames = <String, String>{
  'MUM': 'Mumbai',
  'DEL': 'Delhi',
  'CHN': 'Chennai',
};

String? cityNameFor(String cityCode) => _cityNames[normaliseLabel(cityCode)];

/// The cities with an issued series — what there is a label pool to sync.
///
/// Extending the series to a fourth city means adding it here and to
/// [_cityNames] together, which is why they share one source.
Iterable<String> get issuedCityCodes => _cityNames.keys;

/// Either format — what the scanner accepts.
bool isSampleLabel(String code) => isMjkLabel(code) || isEtbicLabel(code);

/* ────────────────────────────── MJK stickers ────────────────────────────── */

/// Crockford base32: no I, L, O or U, which misread on a smudged thermal label.
const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

final _pattern = RegExp(r'^MJK-[0-9A-HJKMNP-TV-Z]{8}-[0-9A-HJKMNP-TV-Z]$');

String _checkChar(String body) {
  var sum = 0;
  for (final c in body.split('')) {
    sum += _alphabet.indexOf(c);
  }
  return _alphabet[sum % _alphabet.length];
}

/// Upper case and trimmed — the form the server stores and compares.
String normaliseLabel(String code) => code.trim().toUpperCase();

/// Whether this scan is one of ours, check character included.
bool isMjkLabel(String code) {
  final v = normaliseLabel(code);
  if (!_pattern.hasMatch(v)) return false;
  // MJK- =0..3, body =4..11, '-' =12, check =13
  return v[13] == _checkChar(v.substring(4, 12));
}
