import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:kaj_app/core/auth/models.dart';
import 'package:kaj_app/core/db/local_db.dart';
import 'package:kaj_app/core/farm/farm_repository.dart';
import 'package:kaj_app/core/farm/models.dart';
import 'package:kaj_app/features/farm/livestock_screen.dart';
import 'package:kaj_app/l10n/strings.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// A group's births and losses, as its card says them: one is singular —
/// « 1 perte », never « 1 pertes » (4 December, filming the farm's
/// tutorial).
class _Farm extends FarmRepository {
  _Farm(super.client, this.list);

  final List<Herd> list;

  @override
  Future<List<Herd>> herds(String orgId, {bool includeClosed = false}) async => list;

  @override
  Future<List<CropCycle>> cropCycles(String orgId, {bool includeClosed = false}) async => const [];
}

const _farm = OrgSummary(id: 'farm-1', name: 'Golden Acres', profile: 'farm', roles: ['owner']);

Herd _herd(String id, String label, {required double births, required double losses}) =>
    Herd(id: id, species: 'caprin', label: label, headCount: 14, births: births, losses: losses);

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

  testWidgets('one birth, one loss: singular; more: plural', (tester) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final farm = _Farm(client, [
      _herd('h1', 'Chèvres du bas-fond', births: 1, losses: 1),
      _herd('h2', 'Moutons de Tabaski', births: 3, losses: 2),
      _herd('h3', 'Bœufs', births: 0, losses: 1),
    ]);
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('fr'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: LivestockScreen(org: _farm, farm: farm, db: db),
    ));
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(find.text('1 naissance · 1 perte'), findsOneWidget);
    expect(find.text('3 naissances · 2 pertes'), findsOneWidget);
    expect(find.text('0 naissances · 1 perte'), findsOneWidget);
    expect(find.textContaining('1 pertes'), findsNothing);
    expect(find.textContaining('1 naissances'), findsNothing);
  });
}
