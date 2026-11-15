import 'package:intl/intl.dart';

/// The app's one way of writing a time (D9): 12-hour with a lowercase
/// "am"/"pm", as the owner chose — "3:45 pm". The Today card used `h:mm a`
/// while the resume card and the sample record used `HH:mm`, so one run read
/// "3:45 PM" on home and "15:45" a tap later.

/// `3:45 pm`
String clockTime(DateTime t) => _lower(DateFormat('h:mm a').format(t));

/// `15 Nov, 3:45 pm` — lists, the resume card, the sample record.
String dayAndTime(DateTime t) => _lower(DateFormat('d MMM, h:mm a').format(t));

/// `15 Nov 2026, 3:45 pm` — stamped onto photos and signatures.
String fullDateTime(DateTime t) =>
    _lower(DateFormat('d MMM yyyy, h:mm a').format(t));

/// `15 Nov 2026, 3:45:07 pm` — the ticking clock on the signature pad.
String fullDateTimeSeconds(DateTime t) =>
    _lower(DateFormat('d MMM yyyy, h:mm:ss a').format(t));

/// Lowercases only the trailing AM/PM, never a month name.
String _lower(String s) =>
    s.replaceFirstMapped(RegExp(r'(AM|PM)$'), (m) => m[1]!.toLowerCase());
