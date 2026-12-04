import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kaj_app/core/errors.dart';
import 'package:kaj_app/core/l10n/tr.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Every sentence the app says itself when something is refused has its
/// English. Four had none, and an English screen read French: deleting a
/// card that had sold tickets answered « Impossible : cet élément est
/// utilisé ailleurs. » (seen on the owner's phone, 4 December).
void main() {
  tearDown(() => trCurrent = 'fr');

  test('each sentence errors.dart returns has its English', () {
    final src = File('lib/core/errors.dart').readAsStringSync();
    final said = <String>{
      for (final m in RegExp(r'''return\s+(?:translate\(trCurrent,\s*)?(?:"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)')''')
          .allMatches(src))
        (m.group(1) ?? m.group(2)!).replaceAll(r"\'", "'"),
      unexpectedErrorText,
    };
    expect(said.length, greaterThan(10), reason: 'the sentences were found');
    final missing = [for (final fr in said) if (!fr.contains('{') && translate('en', fr) == fr) fr];
    expect(missing, isEmpty, reason: 'no English for: ${missing.join(' | ')}');
  });

  test('the refusals the server leaves to the app, in English', () {
    trCurrent = 'en';
    String say(String code, [String message = 'violates foreign key constraint']) =>
        describeError(PostgrestException(message: message, code: code));
    expect(say('23503'), 'This can\'t be done: something else still uses it.');
    expect(say('42501', 'new row violates row-level security policy'),
        'You are not allowed to do that in this business.');
    expect(say('23505', 'duplicate key value'), isNot(contains('existe')));
    expect(say('P0001', ''), 'That could not be done.');
    trCurrent = 'fr';
    expect(say('23503'), 'Impossible : cet élément est utilisé ailleurs.');
  });
}
