/// What a typed person's name may hold, in one place so the patient form and
/// the hand-over sign-off agree.
///
/// Deliberately one rule: no digits. A name field holding `9876543210` is a
/// mobile number typed into the wrong box, and it used to be saved as the
/// guardian's name (A4). Anything stricter -- letters only, a minimum length --
/// would refuse real names: initials, `D'Souza`, and Tamil script.
library;

/// Any decimal digit in any script, so Tamil and Devanagari digits count too.
final _digit = RegExp(r'\p{Nd}', unicode: true);

/// The message shown on a name field that holds a digit.
const nameDigitsMessage = 'A name cannot contain numbers';

/// True when [name] contains a digit.
bool nameHasDigits(String name) => _digit.hasMatch(name);

/// Form validator for a name field. Blank passes; whether a name is required
/// is the caller's business.
String? nameDigitsError(String? value) =>
    nameHasDigits(value ?? '') ? nameDigitsMessage : null;
