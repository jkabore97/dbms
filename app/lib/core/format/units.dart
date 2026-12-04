import 'package:flutter/widgets.dart';

import '../l10n/tr.dart';

/// A unit after its count, in the plural when the count is: « 24
/// bouteilles », « 2 sacs donnés », « 1 sac », « 1,5 litre », « 1 tête ».
/// A unit is a word the owner typed or chose (« sac », « bouteille »,
/// « plateau ») and was printed as it was kept: « 24 bouteille », « 2 sac
/// donnés » — and the animals' own words the other way: « 1 têtes ».
///
/// In French the plural starts at two (« 1,5 litre », « 0 sac », « 2
/// litres »); in English at anything but one. [language]: 'fr' or 'en', the
/// app's own when left out ([trCurrent]); a screen passes its own
/// ([UnitsOf.unit]).
String unitFor(num count, String? unit, {String? language}) {
  final u = unit?.trim() ?? '';
  if (u.isEmpty) return '';
  final lang = language ?? trCurrent;
  final many = lang == 'en' ? count.abs() != 1 : count.abs() >= 2;
  return many ? pluralUnit(u, language: lang) : u;
}

/// The words of a screen: `context.unit(24, 'bouteille')` → « bouteilles ».
extension UnitsOf on BuildContext {
  String unit(num count, String? unit) => unitFor(count, unit, language: trLanguage);
}

/// [unit] in the plural, as [language] writes it — French unless 'en'.
///
/// French: « sac » → « sacs », « plateau » → « plateaux », « animal » →
/// « animaux », « sac de 50 kg » → « sacs de 50 kg »; a word that already
/// ends in s, x or z stays (« tas », « noix »).
///
/// English: « bag » → « bags », « box » → « boxes », « bunch » → « bunches »,
/// « berry » → « berries », « animal » → « animals », « bag of rice » →
/// « bags of rice ». A word that already ends in a single s stays: a unit
/// typed in the plural (« bags »), or the business's French (« tas »,
/// « colis ») read on an English phone.
///
/// In both, a symbol stays as it is (« kg », « L », « m² », « 1 L »,
/// « head »), and so does a unit with a bracket (« sac(s) »): its plural is
/// written already.
String pluralUnit(String unit, {String language = 'fr'}) {
  final u = unit.trim();
  if (u.contains('(')) return u;
  final english = language == 'en';
  String plural(String w) => _plural(w, english: english);
  final space = u.indexOf(' ');
  if (space < 0) return plural(u);
  // « sac de 50 kg », « seau d'eau »: the first word, when the rest says what
  // is in it. Anything else is a phrase of the owner's, left as it is.
  final first = u.substring(0, space);
  final rest = u.substring(space + 1);
  final lower = rest.toLowerCase();
  final contents = lower.startsWith('de ') ||
      lower.startsWith("d'") ||
      lower.startsWith('d’') ||
      lower.startsWith('à ') ||
      lower.startsWith('of ');
  return contents ? '${plural(first)} $rest' : u;
}

/// Kept as they are: measures and their symbols, in any case (« KG », « L »).
const _symbols = {
  'kg', 'g', 'mg', 't', 'l', 'cl', 'ml', 'dl', 'm', 'cm', 'mm', 'km', 'm²', 'm2', 'm³', 'm3',
  'ha', 'h', 'min', 's', 'pc', 'pcs', 'u', 'f', 'fcfa', 'cfa', '%', '°c', 'oz', 'lb', 'lbs',
  // English counts its livestock by the head: « 10 head ».
  'head',
};

/// -ou that take an x (« choux »); -au/-eu that take an s (« pneus »); -al
/// that keep it with an s (« festivals »); -ail that become -aux (« vitraux »).
const _ouX = {'bijou', 'caillou', 'chou', 'genou', 'hibou', 'joujou', 'pou'};
const _auS = {'landau', 'sarrau', 'pneu', 'bleu', 'émeu'};
const _alS = {'bal', 'carnaval', 'chacal', 'festival', 'récital', 'régal', 'cal', 'étal'};
const _ailAux = {'bail', 'corail', 'émail', 'soupirail', 'travail', 'vantail', 'vitrail'};

String _plural(String w, {required bool english}) {
  if (w.isEmpty) return w;
  final lower = w.toLowerCase();
  if (_symbols.contains(lower)) return w;
  // « 1L », « 400g », « b. », « kg/sac »: a measure, as written.
  if (RegExp(r'[0-9./]').hasMatch(w)) return w;
  final caps = w.length > 1 && w == w.toUpperCase() && w != w.toLowerCase();
  String tail(String t) => caps ? t.toUpperCase() : t;
  if (english) {
    if (lower.endsWith('ss') ||
        lower.endsWith('x') ||
        lower.endsWith('z') ||
        lower.endsWith('ch') ||
        lower.endsWith('sh')) {
      return w + tail('es');
    }
    if (lower.endsWith('s')) return w;
    if (lower.length > 1 &&
        lower.endsWith('y') &&
        !'aeiou'.contains(lower[lower.length - 2])) {
      return w.substring(0, w.length - 1) + tail('ies');
    }
    return w + tail('s');
  }
  if (lower.endsWith('s') || lower.endsWith('x') || lower.endsWith('z')) return w;
  if (_ouX.contains(lower)) return w + tail('x');
  if ((lower.endsWith('au') || lower.endsWith('eu')) && !_auS.contains(lower)) {
    return w + tail('x');
  }
  if (lower.endsWith('al') && !_alS.contains(lower)) {
    return w.substring(0, w.length - 1) + tail('ux');
  }
  if (_ailAux.contains(lower)) return w.substring(0, w.length - 2) + tail('ux');
  return w + tail('s');
}
