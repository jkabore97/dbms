import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:kaj_app/core/auth/models.dart';
import 'package:kaj_app/core/db/local_db.dart';
import 'package:kaj_app/core/farm/animal_sales.dart';
import 'package:kaj_app/core/rates/currency_rates.dart';
import 'package:kaj_app/core/retail/models.dart';
import 'package:kaj_app/core/retail/retail_repository.dart';
import 'package:kaj_app/features/common/step_flow.dart';
import 'package:kaj_app/features/farm/farm_home_screen.dart';
import 'package:kaj_app/features/retail/sale_flow.dart';
import 'package:kaj_app/l10n/strings.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The farm's home said « Reçu 0 F » after a cash sale at its till. The home
/// adds the day's money from the phone (`entries`), and the till sends its
/// sales to the server — at once, or through the outbox — without a word to
/// `entries`. Now a farm's paid sale is noted on the phone under its client
/// uuid (shown only, never sent), and « Reçu » counts it; a credit does not,
/// a sale the server refused for good stops counting, a shop's till notes
/// nothing (its home reads the server's day).

const _eggs = Product(id: 'p-eggs', name: 'Œufs', salePrice: 2500, quantity: 48, unit: 'plateau');

class _Till extends RetailRepository {
  _Till({super.outbox, this.offline = false}) : super(null);

  final bool offline;
  final sales = <Map<String, Object?>>[];

  @override
  Future<String?> waveMerchant(String orgId) async => null;

  @override
  Future<List<CurrencyRate>> currencyRates(String orgId) async => const [];

  @override
  Future<Map<String, String>> photoKeys(String orgId) async => const {};

  @override
  Future<({List<Product> products, bool fromDevice})> tillProducts(String orgId,
          {Duration timeout = const Duration(seconds: 12)}) async =>
      (products: const [_eggs], fromDevice: false);

  @override
  Future<AnimalShelf?> animalsForSale(String orgId,
          {Duration timeout = const Duration(seconds: 12)}) async =>
      null;

  @override
  Future<String> recordSale({
    required String orgId,
    required List<SaleLineDraft> lines,
    String method = 'cash',
    String? note,
    String? clientUuid,
    String? deviceId,
    String? customerName,
    String? customerPhone,
  }) async {
    if (offline) throw const SocketException('Failed host lookup: example.supabase.co');
    sales.add({'method': method, 'uuid': clientUuid, 'customer': customerName});
    return 'sale-${sales.length}';
  }
}

Widget _app(Widget home) => MaterialApp(
      locale: const Locale('fr'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: home,
    );

/// Through the till's steps to its last, then « Enregistrer ».
Future<void> _sell(WidgetTester tester) async {
  for (var i = 0; i < 8 && find.byKey(const Key('flow-save')).evaluate().isEmpty; i++) {
    await tester.tap(find.byKey(const Key('flow-next')));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byKey(const Key('flow-save')));
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> _size(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await initializeDateFormatting('fr_FR', null);
  });

  group('the phone notes a farm sale\'s money', () {
    late LocalDb db;
    setUp(() async => db = await LocalDb.open(path: inMemoryDatabasePath));
    tearDown(() => db.close());

    test('counted in the day\'s money in, once; nothing for nothing; another business untouched',
        () async {
      await db.recordEntry(orgId: 'f1', amount: 1000, direction: 'out', label: 'Carburant');
      await db.noteTakings(orgId: 'f1', clientUuid: 's-1', amount: 2500, method: 'cash');
      await db.noteTakings(orgId: 'f1', clientUuid: 's-1', amount: 2500, method: 'cash');
      await db.noteTakings(orgId: 'f1', clientUuid: 's-2', amount: 0, method: 'cash');
      final day = await db.dayTotals('f1', DateTime.now());
      expect(day.moneyIn, 2500, reason: 'noted twice under one uuid: counted once');
      expect(day.moneyOut, 1000);
      expect((await db.dayTotals('a1', DateTime.now())).moneyIn, 0);
      expect(await db.pendingCount(), 1, reason: 'the note is never sent: only the expense waits');
    });

    test('refused for good: not counted; sent again: counted; dropped: gone', () async {
      await db.queueSale(orgId: 'f1', clientUuid: 's-1', params: const {'p_org_id': 'f1'});
      await db.noteTakings(orgId: 'f1', clientUuid: 's-1', amount: 2500, method: 'cash');
      await db.markRefused('s-1', 'Il ne reste que 10 Œufs');
      expect((await db.dayTotals('f1', DateTime.now())).moneyIn, 0,
          reason: 'the server refused the sale: no money changed hands');

      await db.requeueRefused('s-1');
      expect((await db.dayTotals('f1', DateTime.now())).moneyIn, 2500);

      await db.markRefused('s-1', 'Il ne reste que 10 Œufs');
      await db.dismissRefused('s-1');
      expect((await db.dayTotals('f1', DateTime.now())).moneyIn, 0);
      expect(await db.entriesForDay('f1', DateTime.now()), isEmpty,
          reason: 'the sale never happened: its note goes with it');
    });

    test('a refused entry is not a sale: its row stays as it was', () async {
      final id = await db.recordEntry(orgId: 'f1', amount: 700, direction: 'in', label: 'Recette');
      await db.markRefused(id, 'refusée');
      await db.dismissRefused(id);
      expect(await db.entriesForDay('f1', DateTime.now()), hasLength(1));
    });
  });

  group('the farm\'s till', () {
    testWidgets('a cash sale: its money on the phone', (tester) async {
      await _size(tester);
      final db = (await tester.runAsync(() => LocalDb.open(path: inMemoryDatabasePath)))!;
      addTearDown(() => tester.runAsync(db.close));
      final till = _Till(outbox: db);
      await tester.pumpWidget(_app(SaleFlow(
          orgId: 'f1', retail: till, store: MemoryFlowStore(), products: const [_eggs], farm: true)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sale-pick-p-eggs')));
      await tester.pumpAndSettle();
      await _sell(tester);

      expect(till.sales.single['method'], 'cash');
      final day = (await tester.runAsync(() => db.dayTotals('f1', DateTime.now())))!;
      expect(day.moneyIn, 2500);
      final rows = (await tester.runAsync(() => db.entriesForDay('f1', DateTime.now())))!;
      expect(rows.single['client_uuid'], till.sales.single['uuid'],
          reason: 'under the sale\'s own uuid');
    });

    testWidgets('no signal: the sale waits, its money counts', (tester) async {
      await _size(tester);
      final db = (await tester.runAsync(() => LocalDb.open(path: inMemoryDatabasePath)))!;
      addTearDown(() => tester.runAsync(db.close));
      await tester.pumpWidget(_app(SaleFlow(
          orgId: 'f1',
          retail: _Till(outbox: db, offline: true),
          store: MemoryFlowStore(),
          products: const [_eggs],
          farm: true)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sale-pick-p-eggs')));
      await tester.pumpAndSettle();
      await _sell(tester);

      expect(find.byKey(const Key('sale-done-queued')), findsOneWidget);
      expect(await tester.runAsync(() => db.pendingSales('f1')), 1);
      expect((await tester.runAsync(() => db.dayTotals('f1', DateTime.now())))!.moneyIn, 2500);
    });

    testWidgets('a credit: nothing paid, nothing noted', (tester) async {
      await _size(tester);
      final db = (await tester.runAsync(() => LocalDb.open(path: inMemoryDatabasePath)))!;
      addTearDown(() => tester.runAsync(db.close));
      final till = _Till(outbox: db);
      await tester.pumpWidget(_app(SaleFlow(
          orgId: 'f1',
          retail: till,
          store: MemoryFlowStore(),
          products: const [_eggs],
          farm: true,
          initialMethod: 'credit',
          customerName: 'Moussa')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sale-pick-p-eggs')));
      await tester.pumpAndSettle();
      await _sell(tester);

      expect(till.sales.single['method'], 'credit');
      expect((await tester.runAsync(() => db.dayTotals('f1', DateTime.now())))!.moneyIn, 0);
    });

    testWidgets('a shop\'s till notes nothing: its home reads the server\'s day', (tester) async {
      await _size(tester);
      final db = (await tester.runAsync(() => LocalDb.open(path: inMemoryDatabasePath)))!;
      addTearDown(() => tester.runAsync(db.close));
      final till = _Till(outbox: db);
      await tester.pumpWidget(_app(SaleFlow(
          orgId: 's1', retail: till, store: MemoryFlowStore(), products: const [_eggs])));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sale-pick-p-eggs')));
      await tester.pumpAndSettle();
      await _sell(tester);

      expect(till.sales, hasLength(1));
      expect(await tester.runAsync(() => db.entriesForDay('s1', DateTime.now())), isEmpty);
    });
  });

  testWidgets('the farm\'s home: « Reçu » is the sale, beside the day\'s expense', (tester) async {
    tester.view.physicalSize = const Size(480, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = (await tester.runAsync(() => LocalDb.open(path: inMemoryDatabasePath)))!;
    addTearDown(() => tester.runAsync(db.close));
    const org = OrgSummary(id: 'org-farm', name: 'Ferme Ignace', profile: 'farm');
    await tester.runAsync(() async {
      await db.recordEntry(orgId: org.id, amount: 1000, direction: 'out', label: 'Carburant');
      await db.noteTakings(orgId: org.id, clientUuid: 's-1', amount: 2500, method: 'cash');
    });

    await tester.pumpWidget(_app(FarmHomeScreen(db: db, org: org)));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    await tester.pump();

    Finder money(String pattern) => find.byWidgetPredicate(
        (w) => w is Text && RegExp(pattern).hasMatch(w.data ?? ''));
    expect(find.text('Reçu'), findsOneWidget);
    expect(money(r'^2\s500\s?F'), findsOneWidget, reason: 'was « 0 F » before');
    expect(money(r'^1\s000\s?F'), findsOneWidget);
  });
}
