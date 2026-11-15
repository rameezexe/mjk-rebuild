import 'package:flutter_test/flutter_test.dart';
import 'package:mjk_transport/core/name_rules.dart';

void main() {
  test('a phone number is not a name (A4)', () {
    expect(nameDigitsError('9876543210'), nameDigitsMessage);
    expect(nameDigitsError('Ravi 2'), nameDigitsMessage);
  });

  test('digits in other scripts are caught too', () {
    expect(nameHasDigits('௯௮௭'), isTrue); // Tamil
    expect(nameHasDigits('९८७'), isTrue); // Devanagari
  });

  test('real names pass, including Tamil script and punctuation', () {
    for (final name in [
      'Priya',
      "Anil D'Souza",
      'K. Ramesh',
      'Mary-Ann',
      'முருகன்',
      '',
    ]) {
      expect(nameDigitsError(name), isNull, reason: name);
    }
    expect(nameDigitsError(null), isNull);
  });
}
