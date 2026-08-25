/// Recognises MJK sample labels: `MJK-XXXXXXXX-C`.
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
