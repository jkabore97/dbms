import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:kaj_app/core/auth/models.dart';
import 'package:kaj_app/core/capture/capture_repository.dart';
import 'package:kaj_app/core/capture/models.dart';
import 'package:kaj_app/core/db/local_db.dart';
import 'package:kaj_app/core/l10n/en.dart';
import 'package:kaj_app/core/l10n/tr.dart';
import 'package:kaj_app/features/capture/gallery_screen.dart';
import 'package:kaj_app/l10n/strings.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'tr_literals.dart';

/// « Photos »: each document's type in the person's words. The list showed
/// the code the server keeps — « receipt », « product_photo » — in English
/// in a French app (seen filming the association's expense: its receipt
/// said « receipt » under its name).

class _Capture extends CaptureRepository {
  _Capture({required super.db, required this.library}) : super(null);
  final List<CapturedDocument> library;

  @override
  bool get isConfigured => true;
  @override
  Future<int> drain({int limit = 5}) async => 0;
  @override
  Future<({int waiting, int stuck})> queueHealth([String? orgId]) async => (waiting: 0, stuck: 0);
  @override
  Future<List<CapturedDocument>> documents(String orgId,
          {String? kind, int limit = 60, int offset = 0}) async =>
      library;
  @override
  Future<Uint8List> objectBytes(String key) async => Uint8List(0);
}

CapturedDocument _doc(String id, String? kind) => CapturedDocument(
      id: id,
      key: 'orgs/a1/$id.jpg',
      kind: kind,
      caption: 'Document $id',
      capturedAt: DateTime(2026, 12, 4, 9),
    );

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await initializeDateFormatting('fr_FR', null);
  });

  test('« Reçu|document »: « Reçu » in French, « Receipt » in English; « Reçu » alone is money', () {
    expect(translate('fr', 'Reçu|document'), 'Reçu');
    expect(translate('en', 'Reçu|document'), 'Receipt');
    expect(translate('en', 'Reçu'), 'Received');
    expect(translate('fr', 'Reçu'), 'Reçu');
  });

  test('free text with a bar is shown whole, in both languages: only a phrase of the map has a meaning', () {
    // An article's name, an account's, a server's refusal, a journal line:
    // what the person or the server wrote, never cut at its bar.
    for (final text in [
      'Riz | sac de 25 kg',
      'Huile|bidon de 5 L',
      'Caisse | boutique du marché',
      'Reçu|un sens à venir',
      '|',
    ]) {
      expect(translate('fr', text), text, reason: 'fr: $text');
      expect(translate('en', text), text, reason: 'en: $text');
    }
    expect(translate('en', 'Riz | {n} sacs', {'n': 3}), 'Riz | 3 sacs');
  });

  test('every phrase with a bar that lib/ hands to tr() or translate() is a phrase of the map', () {
    // The bar is read only for a phrase of the English map (translate): one
    // missing from it would show its bar, in French too. tr_coverage checks
    // context.tr('…'); this checks any tr( or translate(…, '…').
    final viaTr = RegExp(r"(\btr|\btranslate)\(\s*([\w.']+,\s*)?$");
    final unescape = RegExp(r'\\(.)');
    final barred = <String>{};
    final missing = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart') || f.path.contains('/l10n/')) continue;
      for (final l in literals(f.readAsStringSync())) {
        if (l.interpolated || !l.text.contains('|') || !viaTr.hasMatch(l.before)) continue;
        final text = l.text.replaceAllMapped(unescape, (m) => m[1] == 'n' ? '\n' : m[1]!);
        barred.add(text);
        if (!enStrings.containsKey(text)) missing.add('${f.path}:${l.line}: $text');
      }
    }
    expect(missing, isEmpty, reason: 'add their English to lib/core/l10n/en.dart');
    expect(barred, contains('Reçu|document'), reason: 'the scan finds the phrases it checks');
  });

  for (final (lang, words) in [
    ('fr', {'1': 'Reçu', '2': 'Facture', '3': 'Photo d’article', '4': 'Logo'}),
    ('en', {'1': 'Receipt', '2': 'Invoice', '3': 'Item photo', '4': 'Logo'}),
  ]) {
    testWidgets('$lang: the type in words; a plain photo and an unknown code say nothing', (tester) async {
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final db = (await tester.runAsync(() => LocalDb.open(path: inMemoryDatabasePath)))!;
      addTearDown(() => tester.runAsync(db.close));
      final capture = _Capture(db: db, library: [
        _doc('1', 'receipt'),
        _doc('2', 'invoice'),
        _doc('3', 'product_photo'),
        _doc('4', 'logo'),
        _doc('5', 'photo'),
        _doc('6', 'something_new'),
        _doc('7', null),
      ]);
      await tester.pumpWidget(MaterialApp(
        locale: Locale(lang),
        localizationsDelegates: Strings.localizationsDelegates,
        supportedLocales: Strings.supportedLocales,
        home: GalleryScreen(
            org: const OrgSummary(id: 'a1', name: 'Entraide', profile: 'association', roles: ['owner']),
            capture: capture),
      ));
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }

      String subtitle(String id) {
        final tile = find.ancestor(of: find.text('Document $id'), matching: find.byType(ListTile));
        return (tester.widget<ListTile>(tile).subtitle as Text).data!;
      }

      for (final e in words.entries) {
        expect(subtitle(e.key), endsWith(' · ${e.value}'), reason: 'document ${e.key}');
      }
      for (final id in ['5', '6', '7']) {
        expect(subtitle(id), isNot(contains(' · ')), reason: 'only the date for document $id');
      }
      const codes = {'receipt', 'invoice', 'product_photo', 'logo', 'photo', 'something_new'};
      for (var id = 1; id <= 7; id++) {
        for (final part in subtitle('$id').split(' · ')) {
          expect(codes, isNot(contains(part)), reason: 'document $id said the code « $part »');
        }
      }
    });
  }
}
