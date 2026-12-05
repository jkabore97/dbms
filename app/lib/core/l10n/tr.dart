import 'package:flutter/widgets.dart';

import '../../l10n/strings.dart';
import 'en.dart';

/// Every screen's words, in the person's language (French or English).
///
/// The French phrase is the key: the code stays readable in the language
/// the app was written in, and a phrase with no English yet simply shows in
/// French rather than as a key name. `{name}` in a phrase is filled from
/// [args]: `context.tr('{n} articles', {'n': 3})`.
///
/// Mooré and Dioula read French here until a speaker writes them (see
/// locale_controller.dart).
extension Tr on BuildContext {
  /// The language is the app's own — the Localizations that carries its
  /// Strings delegate, which follows the person's choice in Compte ›
  /// Langue. A tree without it (a bare test, say) reads French, the
  /// language the app was written in.
  ///
  /// Found without subscribing, so a screen may ask from initState; the app
  /// rebuilds its whole tree when the language changes (main.dart), so no
  /// phrase is left in the old one.
  String tr(String fr, [Map<String, Object?> args = const {}]) =>
      translate(trLanguage, fr, args);

  /// The intl locale for this screen's dates (« 5 oct. » / « Oct 5 »):
  /// see [intlLocale].
  String get trLocale => intlLocale(trLanguage);

  /// 'en' or 'fr' (any other language reads French).
  String get trLanguage {
    final l = findAncestorWidgetOfExactType<Localizations>();
    final ours = l != null && l.delegates.any((d) => d.type == Strings);
    return ours ? l.locale.languageCode : 'fr';
  }
}

/// The app's language right now, for the few places that speak without a
/// BuildContext (the server's refusals, through describeError). Set by the
/// app each time it builds (main.dart).
String trCurrent = 'fr';

/// The intl locale for dates in [language] (default: the app's language
/// now): main.dart loads fr_FR's date names; English is built into intl.
String intlLocale([String? language]) =>
    (language ?? trCurrent) == 'en' ? 'en' : 'fr_FR';

String translate(String language, String fr, [Map<String, Object?> args = const {}]) {
  // A sentence the server wrote before 147 (« Mara Pro complet », « Cadeau
  // de Mara ») is read as its new self, in both languages.
  final key = enStrings.containsKey(fr) ? fr : oldNameText(fr);
  // « Reçu|document »: one French word with two meanings in English (a
  // receipt; money received, « Reçu » alone). What follows the bar says
  // which, for the English map, and is never shown. Only a phrase of the
  // map carries a meaning: any other text that comes through here — an
  // article (« Riz | sac de 25 kg »), an account's name, a server's
  // refusal, a journal line — is shown whole, its bar with it.
  final english = enStrings[key];
  var s = english == null
      ? key
      : language == 'en'
          ? english
          : _beforeBar(key);
  // The elided word takes the phrase's own apostrophe: curly where the
  // phrase already writes one (« l’argent »), straight otherwise, as most
  // of the app's French does — never « L'invitation d’Awa ».
  final apostrophe = key.contains('’') ? '’' : "'";
  // Elided only in French: an English phrase is left as it is written.
  final french = language != 'en' || english == null;
  for (final e in args.entries) {
    final value = '${e.value}';
    // French says « d’Abdoul », « qu’Aïcha »: « de » and « que » lose their
    // e before a word that starts with a vowel — a name, a shop, an article
    // filled in (« 6 000 FCFA de Abdoul Ouédraogo » read wrong).
    if (french && _vowelFirst.hasMatch(value)) s = _elide(s, e.key, apostrophe);
    s = s.replaceAll('{${e.key}}', value);
  }
  return s;
}

/// A phrase of the map's French, without the meaning after its bar.
String _beforeBar(String key) {
  final bar = key.indexOf('|');
  return bar > 0 ? key.substring(0, bar) : key;
}

/// « de {name} » → « d’{name} », « que {name} » → « qu’{name} » (and with
/// a capital), the word on its own: « Commande {name} » stays as it is.
/// [apostrophe] is the phrase's own (’ or ').
String _elide(String phrase, String key, String apostrophe) => phrase.replaceAllMapped(
      RegExp(r'(?<![\wÀ-ÿ])([Dd]e|[Qq]ue) \{' + RegExp.escape(key) + r'\}'),
      (m) => '${m[1]!.substring(0, m[1]!.length - 1)}$apostrophe{$key}',
    );

/// A vowel first (accented, capital or not; not h, not y: « de Hamidou »,
/// « de Yacouba »). Not « ou » before a vowel, said as a w: « de
/// Ouédraogo » (« de OUÉDRAOGO Issa » too), « de Ouagadougou », « de
/// Ouattara », « de Ouahigouya », as French is written here; « d'Ousmane »,
/// « d'Oumarou » elide.
final _vowelFirst = RegExp(
    r'^(?![Oo][Uu][AEIOUYaeiouyÀÂÄÉÈÊËÎÏÔÖÛÜàâäéèêëîïôöûü])[AEIOUaeiouÀÂÄÆÉÈÊËÎÏÔÖŒÙÛÜàâäæéèêëîïôöœùûü]');

/// The product was « Mara » until it became « Marakaj ». A sentence written
/// by a server or a Worker from before the change (migration 147) still
/// says the old name: it is read with the new one, word for word, so a
/// screen never shows both. A sentence that already says « Marakaj » is
/// the new server's and is left as it is (a business or a person called
/// Mara in it stays so). Dart's \b is ASCII-only, so the word's end is
/// spelt out: « Maraîchage » is not the name.
String oldNameText(String text) => text.contains('Marakaj')
    ? text
    : text.replaceAll(_oldName, 'Marakaj');

final _oldName = RegExp(r'(?<![\wÀ-ÿ])Mara(?![\wÀ-ÿ])');
