import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:kaj_app/core/auth/models.dart';
import 'package:kaj_app/core/db/local_db.dart';
import 'package:kaj_app/core/farm/farm_repository.dart';
import 'package:kaj_app/core/farm/models.dart';
import 'package:kaj_app/features/farm/farm_home_screen.dart';
import 'package:kaj_app/features/farm/livestock_screen.dart';
import 'package:kaj_app/l10n/strings.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The farm home's « N cultures » opens the crops, « N animaux » the
/// animals (4 December, filming the farm's tutorials): the home named the
/// tab by its number (`?onglet=1`), the screen reads it by its name
/// (UrlTabsMixin: « animaux », « cultures »), and « 3 cultures » opened the
/// animals. One of each is singular: « 1 culture », « 1 animal ».
class _Farm extends FarmRepository {
  _Farm(super.client, {this.animals = 14, this.herd = 'Chèvres du bas-fond'});

  final int animals;
  final String herd;

  @override
  Future<FarmShape> shape(String orgId) async => FarmShape(herds: 1, animals: animals, cropCycles: 1);

  @override
  Future<List<StockItem>> stockOnHand(String orgId) async => const [];

  @override
  Future<List<Flock>> flocks(String orgId, {bool includeClosed = false}) async => const [];

  @override
  Future<List<Herd>> herds(String orgId, {bool includeClosed = false}) async =>
      [Herd(id: 'h1', species: 'caprin', label: herd, headCount: animals)];

  @override
  Future<List<CropCycle>> cropCycles(String orgId, {bool includeClosed = false}) async =>
      const [CropCycle(id: 'c1', crop: 'Tomates', plotName: 'Jardin')];
}

const _org = OrgSummary(id: 'farm-1', name: 'Golden Acres', profile: 'farm', roles: ['owner']);

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await initializeDateFormatting('fr_FR', null);
  });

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

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  for (final (button, onglet, shown, fab, animals) in const [
    ('1 culture', 'cultures', 'Tomates', 'Culture', 14),
    ('14 animaux', 'animaux', 'Chèvres du bas-fond', 'Groupe', 14),
    ('1 animal', 'animaux', 'Bœuf de labour', 'Groupe', 1),
  ]) {
    testWidgets('« $button » opens its own tab', (tester) async {
      tester.view.physicalSize = const Size(390, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final farm = _Farm(client, animals: animals, herd: shown == 'Tomates' ? 'Chèvres du bas-fond' : shown);
      final router = GoRouter(initialLocation: '/o/farm-1', routes: [
        GoRoute(
          path: '/o/:orgId',
          builder: (_, _) => FarmHomeScreen(db: db, org: _org, farm: farm),
          routes: [
            GoRoute(path: 'troupeau', builder: (_, _) => LivestockScreen(org: _org, farm: farm, db: db)),
          ],
        ),
      ]);
      await tester.pumpWidget(MaterialApp.router(
        locale: const Locale('fr'),
        localizationsDelegates: Strings.localizationsDelegates,
        supportedLocales: Strings.supportedLocales,
        routerConfig: router,
      ));
      await settle(tester);

      await tester.tap(find.text(button));
      await settle(tester);
      expect(router.state.uri.queryParameters['onglet'], onglet);
      expect(find.text(shown), findsOneWidget);
      expect(find.widgetWithText(FloatingActionButton, fab), findsOneWidget);
    });
  }
}
