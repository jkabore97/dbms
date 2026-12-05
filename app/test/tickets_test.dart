import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:kaj_app/core/auth/models.dart';
import 'package:kaj_app/core/errors.dart';
import 'package:kaj_app/core/events/events_repository.dart';
import 'package:kaj_app/core/events/tickets_repository.dart';
import 'package:kaj_app/core/l10n/tr.dart';
import 'package:kaj_app/features/events/events_screens.dart';
import 'package:kaj_app/features/events/tickets_screens.dart';
import 'package:kaj_app/l10n/strings.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// 161, part 1 in the app: the card's « Billetterie » for a business that
/// may sell, the sale laid out (types, where to pay, on), the requests
/// validated or refused with the buyer written to on WhatsApp, and the
/// door — online, then with no signal from the list kept on the phone.
/// 192: deleting a card that sold tickets says what goes with it, and the
/// server's refusals of that deletion read in English too.
const _ticket = '0c0ffee0-0000-4000-8000-000000000001';
const _ticket2 = '0c0ffee0-0000-4000-8000-000000000002';

class _Tickets extends TicketsRepository {
  _Tickets() : super(null);

  final calls = <String>[];
  bool may = true;
  TicketSettings s = const TicketSettings(on: false, payMethods: []);
  final types = <TicketType>[];
  final reqs = <TicketRequest>[];
  final used = <String>{};
  bool offline = false;

  /// The business's money (176).
  String money = 'XOF';

  @override
  Future<String> currency(String eventId) async => money;

  @override
  Future<bool> allowed(String orgId) async => may;

  @override
  Future<TicketSettings> settings(String eventId) async => TicketSettings(
        on: s.on, payMethods: s.payMethods, payWhatsapp: s.payWhatsapp, holdHours: s.holdHours,
        salesCloseAt: s.salesCloseAt, types: List.of(types));

  @override
  Future<void> saveSettings(String eventId, TicketSettings next) async {
    calls.add('settings:on=${next.on},methods=${next.payMethods.length},wa=${next.payWhatsapp},hold=${next.holdHours}');
    s = next;
  }

  @override
  Future<void> saveType(String eventId, TicketType t) async {
    calls.add('type:${t.name}/${t.price.round()}/${t.capacity}');
    types.add(TicketType(id: 't${types.length + 1}', name: t.name, price: t.price, capacity: t.capacity));
  }

  @override
  Future<List<TicketRequest>> requests(String eventId) async => List.of(reqs);

  @override
  Future<void> decide(String requestId, {required bool paid, String? note, String? method}) async {
    calls.add('decide:$requestId=$paid');
    final i = reqs.indexWhere((r) => r.id == requestId);
    final r = reqs[i];
    reqs[i] = TicketRequest(
      id: r.id, ref: r.ref, name: r.name, whatsapp: r.whatsapp, status: paid ? 'paid' : 'refused', total: r.total,
      currency: r.currency, holdUntil: r.holdUntil, createdAt: r.createdAt, lines: r.lines,
    );
  }

  @override
  Future<ScanResult> scan(String ticketId) async {
    calls.add('scan:$ticketId');
    if (offline) throw Exception('Failed host lookup');
    if (ticketId != _ticket && ticketId != _ticket2) return const ScanResult(result: 'unknown');
    if (used.add(ticketId)) return const ScanResult(result: 'valid', holder: 'Tanti Rose', type: 'VIP');
    return const ScanResult(result: 'used', holder: 'Tanti Rose', type: 'VIP');
  }

  @override
  Future<List<DoorTicket>> doorList(String eventId) async => [
        DoorTicket(id: _ticket, holder: 'Tanti Rose', type: 'VIP', status: used.contains(_ticket) ? 'used' : 'valid'),
        DoorTicket(id: _ticket2, holder: 'Oncle Sam', type: 'Standard', status: used.contains(_ticket2) ? 'used' : 'valid'),
      ];

  @override
  Future<List<String>> doorSync(String eventId, List<({String id, DateTime at})> scans) async {
    calls.add('sync:${scans.map((s) => s.id).join(',')}');
    return const [];
  }
}

class _Events extends EventsRepository {
  _Events(this.fake) : super(null);

  final _Tickets fake;

  @override
  TicketsRepository get tickets => fake;

  @override
  Future<EventSummary?> find(String id) async => _event;

  @override
  Future<List<EventRsvp>> rsvps(String eventId) async => const [];

  @override
  Future<List<EventPicture>> pictures(String eventId) async => const [];

  final listed = <bool>[];

  @override
  Future<void> setListed(String id, bool on) async => listed.add(on);
}

final _event = EventSummary(
  id: 'e1', orgId: 'o1', kind: 'concert', card: 'rivage', slug: 'concert-fatim-ab12',
  previewToken: 'f00dbabef00dbabef00dbabe', editToken: 'ed17ed17ed17ed17ed17ed17', title: 'Concert Fatim',
  startsAt: DateTime(2027, 6, 5, 20), place: 'CENASA', content: const {}, rsvpOn: true, albumOn: false,
  published: true, createdAt: DateTime(2026, 10, 31),
);

const _org = OrgSummary(id: 'o1', name: 'Awa Événements', slug: 'awa-evenements', profile: 'events', roles: ['owner'], plan: 'pro');

Future<void> _pump(WidgetTester tester, Widget home, {Locale locale = const Locale('fr')}) async {
  tester.view.physicalSize = const Size(420, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    locale: locale,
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

  test('a ticket QR is read; a guest pass or another link is not', () {
    expect(TicketsRepository.ticketIdFrom('https://marakaj.com/e/concert-fatim-ab12/billet/$_ticket'), _ticket);
    expect(TicketsRepository.ticketIdFrom('https://marakaj.com/e/x/billet/${_ticket.toUpperCase()}/'), _ticket);
    expect(TicketsRepository.ticketIdFrom('https://marakaj.com/e/x/invite/$_ticket'), isNull);
    expect(TicketsRepository.ticketIdFrom(_ticket), isNull);
    expect(EventsRepository.passIdFrom('https://marakaj.com/e/x/billet/$_ticket'), isNull,
        reason: 'a ticket is never taken for a guest pass');
  });

  testWidgets('192: deleting a card that sold tickets says its requests, tickets and journal go too; one that sold none, no word of it',
      (tester) async {
    final t = _Tickets();
    await _pump(tester, EventScreen(events: _Events(t), org: _org, eventId: 'e1'));
    await tester.tap(find.byKey(const Key('event-delete')));
    await tester.pumpAndSettle();
    expect(find.text('Supprimer cette carte ?'), findsOneWidget);
    expect(find.text('Son adresse ne mènera plus nulle part, et les réponses des invités seront effacées.'), findsOneWidget);
    expect(find.byKey(const Key('event-delete-tickets')), findsNothing, reason: 'no request on this card');
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    // one request, refunded since: its buyer, its tickets and its journal still go with the card
    t.reqs.add(TicketRequest(
        id: 'r1', ref: 'MK-1A2B3', name: 'Tanti Rose', whatsapp: '+22670000000', status: 'refunded', total: 10000,
        currency: 'XOF', holdUntil: DateTime(2027, 6, 1), createdAt: DateTime(2027, 5, 30)));
    await tester.tap(find.byKey(const Key('event-delete')));
    await tester.pumpAndSettle();
    expect(find.text('Les demandes de billets, les billets et leur journal seront effacés aussi ; l’argent reste dans vos comptes.'),
        findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    await _pump(tester, EventScreen(key: const Key('en'), events: _Events(t), org: _org, eventId: 'e1'), locale: const Locale('en'));
    await tester.tap(find.byKey(const Key('event-delete')));
    await tester.pumpAndSettle();
    expect(find.text('Delete this card?'), findsOneWidget);
    expect(find.text('The ticket requests, the tickets and their journal will be erased too; the money stays in your books.'),
        findsOneWidget);
  });

  test('192: the server\'s refusals of a card\'s deletion are said in English too', () {
    final before = trCurrent;
    addTearDown(() => trCurrent = before);
    const paid = 'Des billets payés ne sont pas remboursés : dans « Demandes de billets », touchez « Rembourser » pour chacun, puis supprimez la carte.';
    const given = 'Des acheteurs ont indiqué un paiement que vous n\'avez ni validé ni refusé : dans « Demandes de billets », touchez « Payé » ou « Refuser » pour chaque demande, puis supprimez la carte.';
    trCurrent = 'en';
    expect(describeError(const PostgrestException(message: paid, code: 'P0001')),
        'Some paid tickets are not refunded: in “Ticket requests”, tap “Refund” for each, then delete the card.');
    expect(describeError(const PostgrestException(message: given, code: 'P0001')),
        'Some buyers gave a payment you have neither confirmed nor refused: in “Ticket requests”, tap “Paid” or “Refuse” for each request, then delete the card.');
    trCurrent = 'fr';
    expect(describeError(const PostgrestException(message: given, code: 'P0001')), given);
  });

  testWidgets('the card shows « Billetterie » only to a business that may sell', (tester) async {
    final t = _Tickets()..may = false;
    await _pump(tester, EventScreen(events: _Events(t), org: _org, eventId: 'e1'));
    expect(find.byKey(const Key('tickets-card')), findsNothing);
    t.may = true;
    await _pump(tester, EventScreen(key: const Key('again'), events: _Events(t), org: _org, eventId: 'e1'));
    await tester.scrollUntilVisible(find.byKey(const Key('tickets-card')), 200);
    expect(find.text('Billetterie'), findsOneWidget);
    expect(find.text('Le paiement se fait directement à l’organisateur. Marakaj n’encaisse rien.'), findsOneWidget);
  });

  testWidgets('the sale: refused open with nothing to sell; a type, a number, then open', (tester) async {
    final t = _Tickets();
    await _pump(tester, TicketSetupScreen(tickets: t, event: _event));
    await tester.tap(find.byKey(const Key('tickets-on')));
    await tester.pumpAndSettle();
    expect(find.text('Ajoutez d’abord un type de billet.'), findsOneWidget);
    expect(t.calls, isEmpty);

    await tester.tap(find.byKey(const Key('tickets-type-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('ticket-type-name')), 'VIP');
    await tester.enterText(find.byKey(const Key('ticket-type-price')), '5 000');
    await tester.enterText(find.byKey(const Key('ticket-type-places')), '50');
    await tester.tap(find.byKey(const Key('ticket-type-ok')));
    await tester.pumpAndSettle();
    expect(t.calls, ['type:VIP/5000/50']);
    expect(find.textContaining('50 places'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tickets-on')));
    await tester.pumpAndSettle();
    expect(find.text('Ajoutez d’abord un numéro où payer.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tickets-method-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('ticket-method-number')), '70 00 00 01');
    await tester.enterText(find.byKey(const Key('ticket-method-name')), 'Awa K.');
    await tester.tap(find.byKey(const Key('ticket-method-ok')));
    await tester.pumpAndSettle();
    // typed under Burkina (178): stored with its code, read in pairs
    expect(find.text('Orange Money · +226 70 00 00 01'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('tickets-whatsapp')), '70 00 00 01');
    await tester.tap(find.byKey(const Key('tickets-on')));
    await tester.pumpAndSettle();
    expect(t.calls.last, 'settings:on=true,methods=1,wa=+22670000001,hold=72');
    expect(find.text('Vente ouverte : le bouton « Réserver » est sur la carte.'), findsOneWidget);
  });

  testWidgets('the places taken (the owner: « isn\'t the number supposed to decrease? »): said beside the total; never below what is taken', (tester) async {
    final t = _Tickets();
    t.types.add(const TicketType(id: 't1', name: 'Ticket Standard', price: 6000, capacity: 40, taken: 3));
    await _pump(tester, TicketSetupScreen(tickets: t, event: _event));
    expect(find.textContaining('40 places · 3 prises · 37 restantes'), findsOneWidget);
    await tester.tap(find.textContaining('Ticket Standard'));
    await tester.pumpAndSettle();
    expect(find.text('Places au total'), findsOneWidget);
    expect(find.text('3 déjà prises. Vide : illimité.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('ticket-type-places')), '2');
    await tester.tap(find.byKey(const Key('ticket-type-ok')));
    await tester.pumpAndSettle();
    expect(find.text('3 places sont déjà prises : pas moins.'), findsOneWidget);
    expect(t.calls, isEmpty);
  });

  testWidgets('« Où payer » with the keyboard up on a phone: the whole dialog scrolls, nothing squeezed', (tester) async {
    // the owner's screenshot: the keyboard up, only a sliver of « Orange Money » left
    final t = _Tickets();
    await _pump(tester, TicketSetupScreen(tickets: t, event: _event));
    tester.view.physicalSize = const Size(360, 720);
    tester.view.viewInsets = const FakeViewPadding(bottom: 330);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('tickets-method-add')), 120);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tickets-method-add')));
    await tester.pumpAndSettle();
    // the scrolling part is the dialog itself, not a sliver between its title and its buttons
    final room = tester.getRect(find.ancestor(of: find.byType(DropdownButtonFormField<String>), matching: find.byType(Scrollable)).first).height;
    expect(room, greaterThan(200), reason: 'the fields had $room px (126 before: squeezed between the title and the buttons)');
    for (final k in ['ticket-method-number', 'ticket-method-name', 'ticket-method-ok']) {
      await tester.ensureVisible(find.byKey(Key(k)));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(Key(k))).bottom, lessThanOrEqualTo(720 - 330), reason: '$k above the keyboard');
    }
    await tester.enterText(find.byKey(const Key('ticket-method-number')), '70 00 00 01');
    await tester.ensureVisible(find.byKey(const Key('ticket-method-ok')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ticket-method-ok')));
    await tester.pumpAndSettle();
    expect(find.text('Orange Money · +226 70 00 00 01'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a request: WhatsApp with its link, « Payé » confirmed, then the tickets sent', (tester) async {
    final t = _Tickets();
    t.reqs.add(TicketRequest(
      id: 'r1', ref: 'MK-3F9A2', name: 'Tanti Rose', whatsapp: '70 12 34 56', status: 'pending', total: 9000,
      currency: 'XOF', holdUntil: DateTime.now().add(const Duration(days: 2)), createdAt: DateTime(2026, 11, 1),
      txnRef: 'PP2611.1234', lines: const [(name: 'Standard', qty: 2), (name: 'VIP', qty: 1)],
    ));
    final opened = <Uri>[];
    await _pump(tester, TicketRequestsScreen(tickets: t, event: _event, open: (u) async => opened.add(u)));
    expect(find.text('Tanti Rose'), findsOneWidget);
    expect(find.text('Transaction indiquée : PP2611.1234'), findsOneWidget);
    expect(find.text('À valider · 1'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ticket-wa-r1')));
    await tester.pumpAndSettle();
    expect(opened.single.host, 'wa.me');
    expect(opened.single.path, '/22670123456');
    expect(opened.single.queryParameters['text'], contains('https://marakaj.com/e/concert-fatim-ab12/billets/r1'));

    await tester.tap(find.byKey(const Key('ticket-paid-r1')));
    await tester.pumpAndSettle();
    expect(find.text('Paiement reçu ?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ticket-decide-ok')));
    await tester.pumpAndSettle();
    expect(t.calls, ['decide:r1=true']);
    expect(opened.length, 2, reason: 'the tickets go to the buyer on WhatsApp');
    expect(opened.last.queryParameters['text'], contains('votre paiement est bien reçu'));
    expect(find.text('Tanti Rose'), findsNothing, reason: 'no longer waiting');
    await tester.tap(find.byKey(const Key('tickets-show-paid')));
    await tester.pumpAndSettle();
    expect(find.text('Tanti Rose'), findsOneWidget);
  });

  testWidgets('the door: valid once, then used; with no signal, the list on the phone decides and the scans wait',
      (tester) async {
    final t = _Tickets();
    var next = 'https://marakaj.com/e/concert-fatim-ab12/billet/$_ticket';
    await _pump(tester, TicketDoorScreen(tickets: t, event: _event, scan: (_) async => next));

    await tester.tap(find.byKey(const Key('door-scan')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('door-result-valid')), findsOneWidget);
    expect(find.text('Tanti Rose · VIP'), findsOneWidget);
    await tester.tap(find.byKey(const Key('door-scan')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('door-result-used')), findsOneWidget);

    next = 'https://marakaj.com/autre';
    await tester.tap(find.byKey(const Key('door-scan')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('door-result-unknown')), findsOneWidget);

    // The list downloaded; then the signal goes.
    await tester.tap(find.byKey(const Key('door-download')));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 billets sur ce téléphone · 1 entré · '), findsOneWidget, reason: 'one in: « 1 entré »');
    t.offline = true;
    next = 'https://marakaj.com/e/concert-fatim-ab12/billet/$_ticket2';
    await tester.tap(find.byKey(const Key('door-scan')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('door-result-valid')), findsOneWidget);
    expect(find.text('Sans réseau : d’après la liste du téléphone'), findsOneWidget);
    await tester.tap(find.byKey(const Key('door-scan')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('door-result-used')), findsOneWidget, reason: 'the same ticket twice in the hall');

    // Back online: the waiting scan is sent.
    t.offline = false;
    await tester.tap(find.byKey(const Key('door-send')));
    await tester.pumpAndSettle();
    expect(t.calls.last, 'sync:$_ticket2');
    expect(find.byKey(const Key('door-send')), findsNothing);
    expect(await t.keptScans('e1'), isEmpty);
  });

  testWidgets('162: « Événement public » puts a published card on the street', (tester) async {
    final events = _Events(_Tickets()..may = false);
    await _pump(tester, EventScreen(events: events, org: _org, eventId: 'e1'));
    await tester.ensureVisible(find.byKey(const Key('event-listed')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('event-listed')));
    await tester.pumpAndSettle();
    expect(events.listed, [true]);
    expect(find.text('Sur la rue, dans « Événements »'), findsOneWidget);
  });

  // 176: the owner, on « Bilan » in USD — « you didn't fix the currency
  // mismatch issue ». The organiser types and reads the prices in the
  // business's own money, as the buyer and « Bilan » do — never FCFA by default.
  testWidgets('176: a business in USD types and reads its prices in USD, not FCFA', (tester) async {
    final t = _Tickets()..money = 'USD';
    await _pump(tester, TicketSetupScreen(tickets: t, event: _event));
    await tester.tap(find.byKey(const Key('tickets-type-add')));
    await tester.pumpAndSettle();
    expect(find.text('Prix (USD)'), findsOneWidget);
    expect(find.text('Prix (FCFA)'), findsNothing);
    await tester.enterText(find.byKey(const Key('ticket-type-name')), 'VIP');
    await tester.enterText(find.byKey(const Key('ticket-type-price')), '25');
    await tester.tap(find.byKey(const Key('ticket-type-ok')));
    await tester.pumpAndSettle();
    expect(find.textContaining('USD'), findsWidgets);
    expect(find.textContaining('FCFA'), findsNothing);

    final cfa = _Tickets();
    await _pump(tester, TicketSetupScreen(key: const Key('cfa'), tickets: cfa, event: _event));
    await tester.tap(find.byKey(const Key('tickets-type-add')));
    await tester.pumpAndSettle();
    expect(find.text('Prix (FCFA)'), findsOneWidget, reason: 'a business in francs CFA: FCFA');
  });
}
