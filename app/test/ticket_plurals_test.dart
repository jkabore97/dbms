import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:kaj_app/core/events/events_repository.dart';
import 'package:kaj_app/core/events/tickets_repository.dart';
import 'package:kaj_app/features/events/tickets_screens.dart';
import 'package:kaj_app/features/events/tickets_team_screens.dart';
import 'package:kaj_app/l10n/strings.dart';

/// One ticket is « 1 », in the singular. The door said « 11 billets sur ce
/// téléphone · 1 entrés » after its first guest; a type « 1 prises », « 1
/// restantes »; the hold menu « 1 jours » (24 hours); the list kept « 1
/// billets gardés »; the balance « 1 vendus · 1 entrés » (found filming the
/// Événementiel's tutorials). As « 1 perte » (#316): one in the singular,
/// any other count in the plural, in French and in English.
class _Tickets extends TicketsRepository {
  _Tickets() : super(null);

  List<DoorTicket>? kept;
  List<DoorTicket> list = const [];
  List<TicketType> types = const [];
  int hold = 72;
  Map<String, dynamic> report_ = const {};

  @override
  Future<String> currency(String eventId) async => 'XOF';

  @override
  Future<({List<DoorTicket> tickets, DateTime? at})?> keptDoor(String eventId) async =>
      kept == null ? null : (tickets: kept!, at: DateTime(2027, 1, 23, 19, 40));

  @override
  Future<List<({String id, DateTime at})>> keptScans(String eventId) async => const [];

  @override
  Future<void> keepDoor(String eventId, List<DoorTicket> tickets) async => kept = tickets;

  @override
  Future<List<DoorTicket>> doorList(String eventId) async => list;

  @override
  Future<TicketSettings> settings(String eventId) async =>
      TicketSettings(on: true, payMethods: const [], holdHours: hold, types: types);

  @override
  Future<Map<String, dynamic>> report(String eventId) async => report_;
}

final _event = EventSummary(
  id: 'e1', orgId: 'o1', kind: 'concert', card: 'gala', slug: 'soiree-kora-et-balafon',
  previewToken: 'f00dbabef00dbabef00dbabe', editToken: 'ed17ed17ed17ed17ed17ed17', title: 'Soirée Kora & Balafon',
  startsAt: DateTime(2027, 1, 23, 20), place: 'Esplanade de Gounghin', content: const {}, rsvpOn: true, albumOn: false,
  published: true, createdAt: DateTime(2026, 12, 2),
);

DoorTicket _t(String id, {bool used = false}) => DoorTicket(id: id, holder: 'Boris Kaboré', type: 'Standard', status: used ? 'used' : 'valid');

Future<void> _pump(WidgetTester tester, Widget home, {String lang = 'fr'}) async {
  tester.view.physicalSize = const Size(420, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    locale: Locale(lang),
    localizationsDelegates: Strings.localizationsDelegates,
    supportedLocales: Strings.supportedLocales,
    home: home,
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR', null);
    await initializeDateFormatting('en', null);
  });

  testWidgets('the door: one ticket, one in — in the singular, in French and in English', (tester) async {
    final t = _Tickets()..kept = [_t('a', used: true)];
    await _pump(tester, TicketDoorScreen(tickets: t, event: _event));
    expect(find.textContaining('1 billet sur ce téléphone · 1 entré · liste du 23 janv.'), findsOneWidget);
    await _pump(tester, TicketDoorScreen(key: const Key('en'), tickets: t, event: _event), lang: 'en');
    expect(find.textContaining('1 ticket on this phone · 1 in · list from'), findsOneWidget);
  });

  testWidgets('the door: more, or none, in the plural', (tester) async {
    final t = _Tickets()..kept = [_t('a', used: true), _t('b', used: true), _t('c')];
    await _pump(tester, TicketDoorScreen(tickets: t, event: _event));
    expect(find.textContaining('3 billets sur ce téléphone · 2 entrés · liste du'), findsOneWidget);
    t.kept = [_t('a'), _t('b')];
    await _pump(tester, TicketDoorScreen(key: const Key('none'), tickets: t, event: _event));
    expect(find.textContaining('2 billets sur ce téléphone · 0 entrés · liste du'), findsOneWidget);
  });

  testWidgets('the list kept on the phone: « 1 billet gardé »', (tester) async {
    final t = _Tickets()..list = [_t('a')];
    await _pump(tester, TicketDoorScreen(tickets: t, event: _event));
    await tester.tap(find.text('Télécharger la liste'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('1 billet gardé sur ce téléphone.'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
    expect(find.textContaining('1 billet sur ce téléphone · 0 entrés'), findsOneWidget);
  });

  testWidgets('a type: « 1 prise », « 1 restante », « 1 place »; the hold « 1 jour »', (tester) async {
    final t = _Tickets()
      ..hold = 24
      ..types = [
        const TicketType(id: 't1', name: 'Standard', price: 3000, capacity: 300).withTaken(1),
        const TicketType(id: 't2', name: 'Loge', price: 50000, capacity: 1).withTaken(0),
        const TicketType(id: 't3', name: 'VIP', price: 10000, capacity: 10).withTaken(9),
      ];
    await _pump(tester, TicketSetupScreen(tickets: t, event: _event));
    expect(find.textContaining('300 places · 1 prise · 299 restantes'), findsOneWidget);
    expect(find.textContaining('1 place · 0 prises · 1 restante'), findsOneWidget);
    expect(find.textContaining('10 places · 9 prises · 1 restante'), findsOneWidget);
    expect(find.text('1 jour'), findsOneWidget, reason: '24 hours, the hold chosen');
    t.hold = 72;
    await _pump(tester, TicketSetupScreen(key: const Key('3'), tickets: t, event: _event));
    expect(find.text('3 jours'), findsOneWidget);
  });

  testWidgets('the balance, type by type: « 1 vendu · 1 entré »', (tester) async {
    final t = _Tickets()
      ..report_ = {
        'currency': 'XOF',
        'tickets': 5,
        'entered': 1,
        'types': [
          {'name': 'Standard', 'sold': 1, 'capacity': 300, 'entered': 1, 'revenue': 3000},
          {'name': 'VIP', 'sold': 4, 'capacity': null, 'entered': 0, 'revenue': 40000},
        ],
      };
    await _pump(tester, TicketReportScreen(tickets: t, eventId: 'e1', title: 'Soirée Kora & Balafon'));
    expect(find.text('1 vendu / 300 · 1 entré'), findsOneWidget);
    expect(find.text('4 vendus · 0 entrés'), findsOneWidget);
    await _pump(tester, TicketReportScreen(key: const Key('en'), tickets: t, eventId: 'e1', title: 'x'), lang: 'en');
    expect(find.text('1 sold / 300 · 1 in'), findsOneWidget);
    expect(find.text('4 sold · 0 in'), findsOneWidget);
  });
}
