import 'package:flutter/widgets.dart';

import '../l10n/tr.dart';

/// A number to be read, with a decimal comma in French: « 1,7 /jour »,
/// « 2,3 km », « 3,2 % ». The screens wrote `toStringAsFixed`, whose point
/// is English: « 1.7 /jour » in a French app.
///
/// For reading only — never for a field the person edits or a number sent
/// anywhere: those keep the point their parsers read.

/// [v] with exactly [places] decimals, as `toStringAsFixed` (« 2,0 km »).
String fixedText(num v, int places, {String? language}) =>
    _local(v.toStringAsFixed(places), language);

/// [v] whole when it is (« 12 »), else with up to [places] decimals, the
/// trailing zeros dropped (« 1,7 », « 0,25 »).
String decimalText(num v, {int places = 1, String? language}) {
  if (v == v.roundToDouble()) return '${v.round()}';
  var s = v.toStringAsFixed(places);
  // Trailing zeros after the point only: « 120 » with no decimals stays so.
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
  return _local(s, language);
}

String _local(String s, String? language) =>
    (language ?? trCurrent) == 'en' ? s : s.replaceFirst('.', ',');

/// A screen's numbers, in its own language.
extension DecimalsOf on BuildContext {
  String fixed(num v, int places) => fixedText(v, places, language: trLanguage);
  String decimal(num v, {int places = 1}) =>
      decimalText(v, places: places, language: trLanguage);
}
