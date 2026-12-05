// A count of one, in the singular, everywhere it was still written in the plural: the farm's
// home read « 1 animaux en 1 groupe(s) », the last animal for sale « 1 têtes », a flock « 1
// vivants », a crop « Récolte dans 1 jours », the vitrine « Déjà 1 prêts », a tool « Disponible
// dans 1 jours », a spot « 1 vues · 1 commandes », a new group « 1 Chèvres ajoutés » (and « 30
// Poules pondeuses ajoutés »). The rule is the app's own (#316): one in the singular, any other
// count in the plural, in French and in English.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:kaj_app/core/auth/models.dart';
import 'package:kaj_app/core/db/local_db.dart';
import 'package:kaj_app/core/farm/farm_repository.dart';
import 'package:kaj_app/core/farm/models.dart';
import 'package:kaj_app/core/notify/notifications_repository.dart';
import 'package:kaj_app/core/retail/retail_repository.dart';
import 'package:kaj_app/features/admin/spots_card.dart';
import 'package:kaj_app/features/cauris/unlock_sheet.dart';
import 'package:kaj_app/features/farm/farm_home_screen.dart';
import 'package:kaj_app/features/farm/livestock_screen.dart';
import 'package:kaj_app/features/notify/notification_text.dart';
import 'package:kaj_app/features/retail/publish_all_banner.dart';
import 'package:kaj_app/features/retail/sale_flow.dart';
import 'package:kaj_app/l10n/strings.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// A screen's context in [lang], to say things with.
Future<BuildContext> _context(WidgetTester tester, String lang) async {
  late BuildContext context;
  await tester.pumpWidget(MaterialApp(
    key: Key(lang),
    locale: Locale(lang),
    localizationsDelegates: Strings.localizationsDelegates,
    supportedLocales: Strings.supportedLocales,
    home: Builder(builder: (c) {
      context = c;
      return const SizedBox();
    }),
  ));
  return context;
}

class _Shelf extends RetailRepository {
  _Shelf(this.ready) : super(null);
  final int ready;

  @override
  Future<({int published, int ready, int min})?> vitrineShelf(String orgId) async =>
      (published: 0, ready: ready, min: 5);
}

class _Farm extends FarmRepository {
  _Farm(super.client, this.cycles);
  final List<CropCycle> cycles;

  @override
  Future<List<Herd>> herds(String orgId, {bool includeClosed = false}) async => const [];

  @override
  Future<List<CropCycle>> cropCycles(String orgId, {bool includeClosed = false}) async => cycles;
}

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await initializeDateFormatting('fr_FR', null);
  });

  testWidgets('the farm\'s home: « 1 animal en 1 groupe », each count its own word', (tester) async {
    var c = await _context(tester, 'fr');
    expect(livestockLine(c, 1, 1), '1 animal en 1 groupe');
    expect(livestockLine(c, 1, 2), '1 animal en 2 groupes');
    expect(livestockLine(c, 23, 1), '23 animaux en 1 groupe');
    expect(livestockLine(c, 23, 2), '23 animaux en 2 groupes');
    c = await _context(tester, 'en');
    expect(livestockLine(c, 1, 1), '1 animal in 1 group');
    expect(livestockLine(c, 23, 2), '23 animals in 2 groups');
  });

  testWidgets('selling animals: the last one is « 1 tête », « 1 vivant »', (tester) async {
    var c = await _context(tester, 'fr');
    expect(animalsLeft(c, 1, flock: false), '1 tête');
    expect(animalsLeft(c, 10, flock: false), '10 têtes');
    expect(animalsLeft(c, 1, flock: true), '1 vivant');
    expect(animalsLeft(c, 90, flock: true), '90 vivants');
    expect(animalsLeft(c, 1, flock: false, group: 'Chèvres'), 'Chèvres · 1 tête');
    expect(animalsLeft(c, 1, flock: true, group: 'B-2026-07'), 'B-2026-07 · 1 vivant');
    expect(animalsLeft(c, 90, flock: true, group: 'B-2026-07'), 'B-2026-07 · 90 vivants');
    c = await _context(tester, 'en');
    expect(animalsLeft(c, 1, flock: false), '1 head');
    expect(animalsLeft(c, 1, flock: true), '1 alive');
    expect(animalsLeft(c, 1, flock: false, group: 'Chèvres'), 'Chèvres · 1 head');
  });

  testWidgets('a spot\'s numbers: « 1 vue · 1 ouverture · 0 au panier · 1 commande »', (tester) async {
    var c = await _context(tester, 'fr');
    expect(spotStats(c, 1, 1, 0, 1), '1 vue · 1 ouverture · 0 au panier · 1 commande');
    expect(spotStats(c, 120, 14, 3, 2), '120 vues · 14 ouvertures · 3 au panier · 2 commandes');
    c = await _context(tester, 'en');
    expect(spotStats(c, 1, 1, 0, 1), '1 view · 1 open · 0 to basket · 1 order');
    expect(spotStats(c, 120, 14, 3, 2), '120 views · 14 opens · 3 to basket · 2 orders');
  });

  testWidgets('a tool\'s wait: « dans 1 jour »', (tester) async {
    var c = await _context(tester, 'fr');
    expect(UnlockSheet.waitWords(c, 1), 'Disponible avec vos cauris dans 1 jour');
    expect(UnlockSheet.waitWords(c, 23), 'Disponible avec vos cauris dans 23 jours');
    c = await _context(tester, 'en');
    expect(UnlockSheet.waitWords(c, 1), 'Available with your cauris in 1 day');
  });

  testWidgets('the day before a card\'s event, in English: « 1 guest said yes (1 person) »', (tester) async {
    NotificationRow row(int yes, int people) => NotificationRow(
          id: 'n',
          kind: 'event_tomorrow',
          message: 'Demain : « Mariage » — $yes invité${yes == 1 ? '' : 's'} ont dit oui ($people personne${people == 1 ? '' : 's'}). Rappelez-les depuis Invités.',
          createdAt: DateTime(2027, 1, 22, 9),
          params: {'to': 'shop', 'title': 'Mariage', 'yes': yes, 'people': people},
        );
    var c = await _context(tester, 'en');
    expect(notificationLine(c, row(1, 1)), 'Tomorrow: “Mariage” — 1 guest said yes (1 person). Remind them from Guests.');
    expect(notificationLine(c, row(1, 3)), 'Tomorrow: “Mariage” — 1 guest said yes (3 people). Remind them from Guests.');
    expect(notificationLine(c, row(2, 5)), 'Tomorrow: “Mariage” — 2 guests said yes (5 people). Remind them from Guests.');
    // A French phone reads the server's own line (159).
    c = await _context(tester, 'fr');
    expect(notificationLine(c, row(2, 5)), row(2, 5).message);
  });

  testWidgets('the vitrine: « Déjà 1 prêt pour la vitrine »', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    for (final (ready, words) in [(1, 'Déjà 1 prêt pour la vitrine'), (3, 'Déjà 3 prêts pour la vitrine')]) {
      await tester.pumpWidget(MaterialApp(
        key: Key('$ready'),
        home: Scaffold(body: PublishAllBanner(orgId: 'o', retail: _Shelf(ready))),
      ));
      await tester.pumpAndSettle();
      expect(find.text(words), findsOneWidget);
    }
  });

  group('a crop\'s harvest day', () {
    late LocalDb db;
    late SupabaseClient client;
    setUp(() async {
      db = await LocalDb.open(path: inMemoryDatabasePath);
      client = SupabaseClient('https://example.supabase.co', 'sb_publishable_test');
    });
    tearDown(() async {
      await client.dispose();
      await db.close();
    });

    testWidgets('« Récolte dans 1 jour », « Récolte aujourd\'hui », « À récolter depuis 1 jour »', (tester) async {
      tester.view.physicalSize = const Size(390, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final farm = _Farm(client, const [
        CropCycle(id: 'c1', crop: 'Maïs', daysToHarvest: 1),
        CropCycle(id: 'c2', crop: 'Arachide', daysToHarvest: 0),
        CropCycle(id: 'c3', crop: 'Sorgho', daysToHarvest: -1),
        CropCycle(id: 'c4', crop: 'Niébé', daysToHarvest: 12),
      ]);
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: Strings.localizationsDelegates,
        supportedLocales: Strings.supportedLocales,
        home: LivestockScreen(
            org: const OrgSummary(id: 'farm-1', name: 'Golden Acres', profile: 'farm', roles: ['owner']),
            farm: farm,
            db: db),
      ));
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      await tester.tap(find.text('Cultures'));
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.text('Récolte dans 1 jour'), findsOneWidget);
      expect(find.text('Récolte aujourd\'hui'), findsOneWidget);
      expect(find.text('À récolter depuis 1 jour'), findsOneWidget);
      expect(find.text('Récolte dans 12 jours'), findsOneWidget);
      expect(find.textContaining('1 jours'), findsNothing);
      expect(find.textContaining('0 jours'), findsNothing);
    });
  });
}
