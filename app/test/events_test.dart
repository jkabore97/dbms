import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:kaj_app/core/auth/models.dart';
import 'package:kaj_app/core/events/events_repository.dart';
import 'package:kaj_app/features/admin/center/settings_section.dart';
import 'package:kaj_app/features/events/events_home_screen.dart';
import 'package:kaj_app/features/events/events_screens.dart';
import 'package:kaj_app/features/events/templates_gallery_screen.dart';
import 'package:kaj_app/l10n/strings.dart';

/// 152 and 153: Événementiel in the app — the Événementiel's home and its
/// bar, « Nouvelle carte » (the words, then the design from the gallery,
/// or the design first), one card's page (preview, link, published,
/// answers), the guests' list, and Réglages' ninth card with its switch.
class _Events extends EventsRepository {
  _Events() : super(null);

  final calls = <String>[];
  final rows = <EventSummary>[];
  final answers = <String, List<EventRsvp>>{};
  final pictures0 = <EventPicture>[];
  Object? failWith;

  @override
  Future<List<EventPicture>> pictures(String eventId) async => List.of(pictures0);

  @override
  String? pictureUrl(String key, {int width = 400}) => null;

  @override
  Future<void> removePicture(String key) async {
    calls.add('remove:$key');
    pictures0.removeWhere((p) => p.key == key);
  }

  @override
  Future<void> setAlbumOn(String id, bool on) async {
    calls.add('album:$id=$on');
  }

  @override
  Future<void> setArrived(String id, bool on) async {
    calls.add('arrived:$id=$on');
    for (final k in answers.keys) {
      answers[k] = [
        for (final r in answers[k]!)
          r.id == id
              ? EventRsvp(id: r.id, name: r.name, people: r.people, answer: r.answer, message: r.message, extra: r.extra,
                  createdAt: r.createdAt, eventId: r.eventId, eventTitle: r.eventTitle, arrivedAt: on ? DateTime(2027, 6, 5, 18, 5) : null)
              : r,
      ];
    }
  }

  /// The server's refusal of a design (157: a Premium design off Pro).
  Object? failCard;

  @override
  Future<void> setCard(String id, String card) async {
    if (failCard != null) throw failCard!;
    calls.add('card:$id=$card');
    final i = rows.indexWhere((r) => r.id == id);
    if (i < 0) return;
    final r = rows[i];
    rows[i] = EventSummary(
      id: r.id, orgId: r.orgId, kind: r.kind, card: card, slug: r.slug, previewToken: r.previewToken,
      editToken: r.editToken, title: r.title, startsAt: r.startsAt, place: r.place, content: r.content, rsvpOn: r.rsvpOn,
      albumOn: r.albumOn, published: r.published, createdAt: r.createdAt, hasDoc: r.hasDoc,
    );
  }

  /// The card made over in Studio (171): its guests see its document.
  void studio(String id, {bool on = true}) {
    final i = rows.indexWhere((r) => r.id == id);
    final r = rows[i];
    rows[i] = EventSummary(
      id: r.id, orgId: r.orgId, kind: r.kind, card: r.card, slug: r.slug, previewToken: r.previewToken,
      editToken: r.editToken, title: r.title, startsAt: r.startsAt, place: r.place, content: r.content, rsvpOn: r.rsvpOn,
      albumOn: r.albumOn, published: r.published, createdAt: r.createdAt, hasDoc: on,
    );
  }

  @override
  Future<void> clearDoc(String slug, String editToken) async {
    calls.add('doc-clear:$slug/$editToken');
    final i = rows.indexWhere((r) => r.slug == slug && r.editToken == editToken);
    if (i >= 0) studio(rows[i].id, on: false);
  }

  ({DateTime? startsAt, String? tz})? lastUpdate;
  String? lastCreateTz;

  @override
  Future<void> update(String id, {required String title, required String kind, DateTime? startsAt, String? place, String? tz}) async {
    calls.add('update:$id');
    lastUpdate = (startsAt: startsAt, tz: tz);
    // as the server keeps it: the instant on the zone's clock
    final zoned = EventsRepository.onZone(startsAt, tz);
    startsAt = zoned.$1?.toLocal();
    final i = rows.indexWhere((r) => r.id == id);
    if (i < 0) return;
    final r = rows[i];
    rows[i] = EventSummary(
      id: r.id, orgId: r.orgId, kind: kind, card: r.card, slug: r.slug, previewToken: r.previewToken,
      editToken: r.editToken, title: title, startsAt: startsAt, place: place, content: r.content, rsvpOn: r.rsvpOn,
      albumOn: r.albumOn, published: r.published, createdAt: r.createdAt, tz: zoned.$2 ?? r.tz, hasDoc: r.hasDoc,
    );
  }

  @override
  bool get isConfigured => true;

  @override
  Future<bool> isPublic() async => false;

  @override
  Future<List<EventTemplate>> templates() async => knownTemplates;

  @override
  Future<List<EventSummary>> list(String orgId) async {
    if (failWith != null) throw failWith!;
    return [for (final r in rows) if (r.orgId == orgId) r];
  }

  @override
  Future<EventSummary?> find(String id) async {
    for (final r in rows) {
      if (r.id == id) return r;
    }
    return null;
  }

  @override
  Future<EventSummary> create({
    required String orgId,
    required String title,
    required String kind,
    required String card,
    DateTime? startsAt,
    String? place,
    String? tz,
  }) async {
    calls.add('create:$title/$kind/$card/${startsAt?.toIso8601String() ?? '-'}/${place ?? '-'}');
    lastCreateTz = tz;
    startsAt = EventsRepository.onZone(startsAt, tz).$1?.toLocal();
    final e = EventSummary(
      id: 'e${rows.length + 1}',
      orgId: orgId,
      kind: kind,
      card: card,
      slug: '${title.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-')}-ab12',
      previewToken: 'f00dbabef00dbabef00dbabe',
      editToken: 'ed17ed17ed17ed17ed17ed17',
      title: title,
      startsAt: startsAt,
      place: place,
      tz: tz,
      content: {'type': kind, 't:names': title},
      rsvpOn: true,
      albumOn: true,
      published: false,
      createdAt: DateTime(2026, 10, 31),
    );
    rows.insert(0, e);
    return e;
  }

  @override
  Future<void> publish(String id, bool on) async {
    calls.add('publish:$id=$on');
    final i = rows.indexWhere((r) => r.id == id);
    final r = rows[i];
    rows[i] = EventSummary(
      id: r.id, orgId: r.orgId, kind: r.kind, card: r.card, slug: r.slug, previewToken: r.previewToken,
      editToken: r.editToken, title: r.title, startsAt: r.startsAt, place: r.place, content: r.content, rsvpOn: r.rsvpOn,
      albumOn: r.albumOn, published: on, createdAt: r.createdAt, hasDoc: r.hasDoc,
    );
  }

  @override
  Future<void> setRsvpOn(String id, bool on) async {
    calls.add('rsvp_on:$id=$on');
  }

  @override
  Future<void> delete(String id) async {
    calls.add('delete:$id');
    rows.removeWhere((r) => r.id == id);
  }

  @override
  Future<List<EventRsvp>> rsvps(String eventId) async => answers[eventId] ?? const [];

  @override
  Future<List<EventRsvp>> allRsvps(String orgId) async {
    if (failWith != null) throw failWith!;
    return [
      for (final e in rows)
        for (final r in answers[e.id] ?? const <EventRsvp>[])
          EventRsvp(
            id: r.id, name: r.name, people: r.people, answer: r.answer, message: r.message,
            extra: r.extra, createdAt: r.createdAt, eventId: e.id, eventTitle: e.title,
          ),
    ];
  }
}

const _org = OrgSummary(id: 'o1', name: 'Awa Événements', slug: 'awa-evenements', profile: 'events', roles: ['owner']);

/// A Pro business (157): the Premium designs are its to use.
const _proOrg = OrgSummary(id: 'o2', name: 'Béa Événements', slug: 'bea-evenements', profile: 'events', roles: ['owner'], plan: 'pro');

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(400, 860);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    locale: const Locale('fr'),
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

  test('a card made over in Studio (171) is read as such: a document with its blocks, as the site decides it', () {
    EventSummary read(Object? doc) => EventSummary.fromJson({
          'id': 'e1', 'org_id': 'o1', 'slug': 'ines-thomas-ab12', 'created_at': '2026-10-31T10:00:00Z',
          if (doc != #absent) 'doc': doc,
        });
    expect(read({'v': 2, 'theme': {}, 'blocks': []}).hasDoc, isTrue);
    expect(read(null).hasDoc, isFalse);
    expect(read(#absent).hasDoc, isFalse, reason: 'a row read without it');
    expect(read({'v': 2}).hasDoc, isFalse, reason: 'no blocks: the site draws the design');
  });

  group('the list and the new card', () {
    testWidgets('empty: a word and the button; the words, then the design from the gallery, then the card',
        (tester) async {
      final repo = _Events();
      await _pump(tester, EventsScreen(events: repo, org: _org, now: () => DateTime(2026, 10, 31)));
      expect(find.text('Aucune carte pour le moment'), findsOneWidget);
      await tester.tap(find.byKey(const Key('event-new')));
      await tester.pumpAndSettle();
      expect(find.text('Nouvelle carte'), findsWidgets);
      // No name: told, nothing created.
      await tester.tap(find.byKey(const Key('event-save')));
      await tester.pumpAndSettle();
      expect(find.text('Donnez un nom à l’événement : les prénoms, le nom de la fête.'), findsOneWidget);
      expect(repo.calls, isEmpty);
      await tester.enterText(find.byKey(const Key('event-title')), 'Inès & Thomas');
      await tester.enterText(find.byKey(const Key('event-place')), 'Villa Serena');
      await tester.tap(find.byKey(const Key('event-kind')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Anniversaire').last);
      await tester.pumpAndSettle();
      // « Choisir le modèle »: the gallery, for this card, the birthday's
      // design first.
      expect(find.text('Choisir le modèle'), findsOneWidget);
      await tester.tap(find.byKey(const Key('event-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('gallery-for')), findsOneWidget);
      expect(find.text('Le modèle de « Inès & Thomas »'), findsOneWidget);
      expect(find.byKey(const Key('gallery-tabs')), findsOneWidget);
      expect(find.byKey(const Key('template-anniv')), findsOneWidget);
      expect(repo.calls, isEmpty, reason: 'nothing created before a design is chosen');
      // A tap shows the design large (155b); the button creates the card.
      await tester.tap(find.byKey(const Key('template-anniv')));
      await tester.pumpAndSettle();
      expect(find.text('Créer la carte avec ce modèle'), findsOneWidget);
      expect(repo.calls, isEmpty, reason: 'nothing created before the button');
      await tester.tap(find.byKey(const Key('template-use')));
      await tester.pumpAndSettle();
      expect(repo.calls, ['create:Inès & Thomas/anniversaire/anniv/-/Villa Serena']);
      // Opened on the new card's page.
      expect(find.byKey(const Key('event-preview')), findsOneWidget);
      expect(find.text('Brouillon'), findsOneWidget);
      expect(find.textContaining('modèle Trente'), findsOneWidget);
      // Back: the list has it.
      Navigator.of(tester.element(find.byKey(const Key('event-preview')))).pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('event-e1')), findsOneWidget);
      expect(find.text('Inès & Thomas'), findsOneWidget);
    });

    testWidgets('the animated family is the gallery\'s second tab, the Premium films marked', (tester) async {
      final repo = _Events();
      // A Pro business: the Premium film is its to use (157).
      await _pump(tester, TemplatesGalleryScreen(
          events: repo, org: _proOrg, draft: const EventDraft(title: 'Gala', kind: 'gala')));
      expect(find.byKey(const Key('template-come')), findsOneWidget);
      expect(find.byKey(const Key('template-anime_lotus_p')), findsNothing);
      await tester.tap(find.byKey(const Key('family-anime')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('template-anime_lettre')), findsOneWidget);
      await tester.dragUntilVisible(
          find.byKey(const Key('template-anime_lotus_p')), find.byType(GridView).last, const Offset(0, -400));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('template-anime_lotus_p')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('template-anime_lotus_p')), findsOneWidget);
      expect(find.text('Premium'), findsWidgets);
      await tester.tap(find.byKey(const Key('template-anime_lotus_p')));
      await tester.pumpAndSettle();
      expect(find.text('Étang de lotus'), findsWidgets);
      await tester.tap(find.byKey(const Key('template-use')));
      await tester.pumpAndSettle();
      expect(repo.calls, ['create:Gala/gala/anime_lotus_p/-/-']);
    });

    testWidgets('browsing the designs: one chosen first, then the words, then the card', (tester) async {
      final repo = _Events();
      await _pump(tester, TemplatesGalleryScreen(events: repo, org: _org, now: () => DateTime(2026, 10, 31)));
      expect(find.text('Modèles'), findsOneWidget);
      await tester.tap(find.byKey(const Key('template-come')));
      await tester.pumpAndSettle();
      expect(find.text('Utiliser ce modèle'), findsOneWidget);
      await tester.tap(find.byKey(const Key('template-use')));
      await tester.pumpAndSettle();
      // No card yet: « Pour quelle carte ? » offers a new one only.
      expect(find.text('Pour quelle carte ?'), findsOneWidget);
      expect(find.byKey(const Key('use-new-card')), findsOneWidget);
      expect(find.byKey(const Key('use-card-e1')), findsNothing);
      await tester.tap(find.byKey(const Key('use-new-card')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('event-card-chosen')), findsOneWidget);
      expect(find.text('Modèle : Côme'), findsOneWidget);
      expect(find.text('Créer la carte'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('event-title')), 'Inès & Thomas');
      await tester.tap(find.byKey(const Key('event-save')));
      await tester.pumpAndSettle();
      expect(repo.calls, ['create:Inès & Thomas/mariage/come/-/-']);
      expect(find.byKey(const Key('event-preview')), findsOneWidget);
    });

    testWidgets('« Voir le modèle en vrai »: the site\'s sample page for the design, through the app\'s own opener',
        (tester) async {
      final repo = _Events();
      final opened = <Uri>[];
      await _pump(tester, TemplatesGalleryScreen(events: repo, org: _org, open: (u) async => opened.add(u)));
      await tester.tap(find.byKey(const Key('template-come')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('template-demo')));
      await tester.pumpAndSettle();
      expect(opened, hasLength(1));
      expect(opened.single.path, '/modele/come');
      expect(repo.calls, isEmpty);
    });

    testWidgets('browsing with a card already made: « Pour quelle carte ? » gives it the design, its words kept',
        (tester) async {
      final repo = _Events();
      final e = await repo.create(
          orgId: 'o1', title: 'Inès & Thomas', kind: 'mariage', card: 'come',
          startsAt: DateTime(2027, 6, 5, 15), place: 'Villa Serena');
      await _pump(tester, TemplatesGalleryScreen(events: repo, org: _org, now: () => DateTime(2026, 10, 31)));
      await tester.tap(find.byKey(const Key('template-ravello')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('template-use')));
      await tester.pumpAndSettle();
      expect(find.text('Pour quelle carte ?'), findsOneWidget);
      expect(find.byKey(Key('use-card-${e.id}')), findsOneWidget);
      expect(find.text('Inès & Thomas'), findsOneWidget);
      await tester.tap(find.byKey(Key('use-card-${e.id}')));
      await tester.pumpAndSettle();
      expect(repo.calls.last, 'card:${e.id}=ravello');
      // On the card's page, with its new design and its own words.
      expect(find.byKey(const Key('event-preview')), findsOneWidget);
      expect(find.textContaining('modèle Ravello'), findsOneWidget);
      expect(find.text('Villa Serena'), findsOneWidget);
    });

    testWidgets('a Premium design is Marakaj Pro\'s (157): a free business is shown the way to Pro, a Pro one the design', (tester) async {
      final repo = _Events();
      final lotus = knownTemplates.firstWhere((t) => t.key == 'anime_lotus_p');
      await _pump(tester, TemplatePreviewScreen(events: repo, org: _org, template: lotus, open: (u) async {}));
      expect(find.text('Modèle Premium : passer à Marakaj Pro'), findsOneWidget);
      await tester.scrollUntilVisible(find.byKey(const Key('template-premium-note')), 300, scrollable: find.byType(Scrollable).first);
      expect(find.byKey(const Key('template-premium-note')), findsOneWidget);
      await tester.tap(find.byKey(const Key('template-use')));
      await tester.pumpAndSettle();
      expect(repo.calls, isEmpty, reason: 'nothing made');
      expect(find.text('Ce modèle fait partie de Marakaj Pro. Ouvrez Compte › Marakaj Pro.'), findsOneWidget);
      // A Pro business: the design to use, as any other.
      await _pump(tester, TemplatePreviewScreen(events: repo, org: _proOrg, template: lotus, open: (u) async {}));
      expect(find.text('Utiliser ce modèle'), findsOneWidget);
      expect(find.byKey(const Key('template-premium-note')), findsNothing);
    });

    testWidgets('the guest pass (158): a guest marked present from the card, and the pass address read', (tester) async {
      final repo = _Events();
      final e = await repo.create(orgId: 'o1', title: 'Inès & Thomas', kind: 'mariage', card: 'come');
      repo.answers[e.id] = [
        EventRsvp(id: '0f0f0f0f-0f0f-4f0f-8f0f-0f0f0f0f0f0f', name: 'Tanti Rose', people: 2, answer: 'oui', message: null,
            extra: const {}, createdAt: DateTime(2027, 5, 1)),
        EventRsvp(id: '1f1f1f1f-1f1f-4f1f-8f1f-1f1f1f1f1f1f', name: 'Oncle Sam', people: 1, answer: 'non', message: null,
            extra: const {}, createdAt: DateTime(2027, 5, 2)),
      ];
      await _pump(tester, EventScreen(events: repo, org: _org, eventId: e.id, open: (u) async {}));
      await tester.scrollUntilVisible(find.byKey(const Key('rsvp-arrived-0f0f0f0f-0f0f-4f0f-8f0f-0f0f0f0f0f0f')), 300,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('Présent'), findsOneWidget, reason: 'the one who comes may be marked');
      expect(find.byKey(const Key('rsvp-arrived-1f1f1f1f-1f1f-4f1f-8f1f-1f1f1f1f1f1f')), findsNothing, reason: 'not the one who does not');
      await tester.ensureVisible(find.byKey(const Key('rsvp-arrived-0f0f0f0f-0f0f-4f0f-8f0f-0f0f0f0f0f0f')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('rsvp-arrived-0f0f0f0f-0f0f-4f0f-8f0f-0f0f0f0f0f0f')));
      await tester.pumpAndSettle();
      expect(repo.calls.last, 'arrived:0f0f0f0f-0f0f-4f0f-8f0f-0f0f0f0f0f0f=true');
      expect(find.text('Arrivé'), findsOneWidget);
      expect(find.textContaining('Arrivé à 18:05'), findsOneWidget, reason: 'the list re-read says when');
      expect(EventsRepository.passIdFrom('https://marakaj.com/e/ines-thomas-ab12/invite/0F0F0F0F-0f0f-4f0f-8f0f-0f0f0f0f0f0f'),
          '0f0f0f0f-0f0f-4f0f-8f0f-0f0f0f0f0f0f');
      expect(EventsRepository.passIdFrom('0f0f0f0f-0f0f-4f0f-8f0f-0f0f0f0f0f0f'), '0f0f0f0f-0f0f-4f0f-8f0f-0f0f0f0f0f0f');
      expect(EventsRepository.passIdFrom('MARAKAJ-EVENT|demo|Tanti Rose'), isNull);
      expect(EventsRepository.passIdFrom('https://marakaj.com/e/ines-thomas-ab12'), isNull);
    });

    testWidgets('the reminder (159): a guest who left a WhatsApp has the button, with the words written for them', (tester) async {
      final repo = _Events();
      final e = await repo.create(orgId: 'o1', title: 'Inès & Thomas', kind: 'mariage', card: 'come',
          startsAt: DateTime(2027, 6, 5, 15), place: 'Villa Serena');
      repo.answers[e.id] = [
        EventRsvp(id: '0f0f0f0f-0f0f-4f0f-8f0f-0f0f0f0f0f0f', name: 'Tanti Rose', people: 2, answer: 'oui', message: null,
            extra: const {'whatsapp': '70 12 34 56'}, createdAt: DateTime(2027, 5, 1)),
        EventRsvp(id: '1f1f1f1f-1f1f-4f1f-8f1f-1f1f1f1f1f1f', name: 'Oncle Sam', people: 1, answer: 'oui', message: null,
            extra: const {}, createdAt: DateTime(2027, 5, 2)),
      ];
      final opened = <Uri>[];
      await _pump(tester, EventScreen(events: repo, org: _org, eventId: e.id, open: (u) async => opened.add(u)));
      await tester.scrollUntilVisible(find.byKey(const Key('rsvp-whatsapp-0f0f0f0f-0f0f-4f0f-8f0f-0f0f0f0f0f0f')), 300,
          scrollable: find.byType(Scrollable).first);
      expect(find.byKey(const Key('rsvp-whatsapp-1f1f1f1f-1f1f-4f1f-8f1f-1f1f1f1f1f1f')), findsNothing, reason: 'no number, no button');
      expect(find.textContaining('WhatsApp : 70 12 34 56'), findsOneWidget);
      await tester.tap(find.byKey(const Key('rsvp-whatsapp-0f0f0f0f-0f0f-4f0f-8f0f-0f0f0f0f0f0f')));
      await tester.pumpAndSettle();
      expect(opened, hasLength(1));
      expect(opened.single.host, 'wa.me');
      expect(opened.single.path, '/22670123456', reason: 'a Burkina number of eight given its code');
      expect(opened.single.queryParameters['text'],
          'Bonjour Tanti Rose, petit rappel : « Inès & Thomas », c’est samedi 5 juin à 15:00, Villa Serena. À très vite !');
      expect(whatsappDigits('+226 70 12 34 56'), '22670123456');
      expect(whatsappDigits('0033 6 12 34 56 78'), '33612345678');
      expect(whatsappDigits('bonjour'), isNull);
    });

    testWidgets('« Envoyer sur WhatsApp »: the card\'s message as the site writes it; without the site, the link alone', (tester) async {
      // the owner: « a better WhatsApp sharing text » — the invitation, the day, the place, what to do, the link
      final repo = _Events();
      final e = await repo.create(orgId: 'o1', title: 'Inès & Thomas', kind: 'mariage', card: 'come',
          startsAt: DateTime(2027, 6, 5, 15), place: 'Villa Serena');
      final opened = <Uri>[], asked = <Uri>[];
      const said = '💍 *Vous êtes invités au mariage d’Inès & Thomas* !\n\n📅 Samedi 5 juin 2027 à 15 h';
      await _pump(tester, EventScreen(events: repo, org: _org, eventId: e.id, open: (u) async => opened.add(u),
          readText: (u) async {
            asked.add(u);
            return '$said\n\n💌 Ouvrez l’invitation et confirmez votre présence :\nhttps://marakaj.com/e/${e.slug}?apercu=${e.previewToken}';
          }));
      await tester.ensureVisible(find.byKey(const Key('event-whatsapp')));
      await tester.tap(find.byKey(const Key('event-whatsapp')));
      await tester.pumpAndSettle();
      expect(asked.single.host, 'marakaj.com');
      expect(asked.single.path, '/e/${e.slug}/message');
      expect(asked.single.queryParameters['apercu'], e.previewToken, reason: 'a draft: asked with its preview link');
      expect(opened.single.host, 'wa.me');
      expect(opened.single.queryParameters['text'], startsWith(said), reason: 'the message, word for word');

      opened.clear();
      await _pump(tester, EventScreen(events: repo, org: _org, eventId: e.id, open: (u) async => opened.add(u),
          readText: (u) async => throw Exception('pas de réseau')));
      await tester.ensureVisible(find.byKey(const Key('event-whatsapp')));
      await tester.tap(find.byKey(const Key('event-whatsapp')));
      await tester.pumpAndSettle();
      expect(opened.single.queryParameters['text'], 'https://marakaj.com/e/${e.slug}?apercu=${e.previewToken}',
          reason: 'no site: the link alone, its preview says the rest');
    });

    testWidgets('« Modifier les infos » reads and saves the hour on the card\'s own clock, its zone kept', (tester) async {
      // the owner's screenshot: in Newark, a card at 10 h in Ouagadougou read « 05:00 » here, and a
      // save would have moved the card to New York's clock
      final repo = _Events();
      final made = await repo.create(
          orgId: 'o1', title: 'Phanuel & Espérance', kind: 'dot', card: 'anime_cerisiers',
          startsAt: DateTime.utc(2026, 11, 21, 10).toLocal(), place: 'Bazoulé');
      repo.rows[0] = EventSummary(
        id: made.id, orgId: 'o1', kind: 'dot', card: 'anime_cerisiers', slug: made.slug, previewToken: made.previewToken,
        editToken: made.editToken, title: made.title, startsAt: DateTime.utc(2026, 11, 21, 10).toLocal(), place: 'Bazoulé',
        content: const {}, rsvpOn: true, albumOn: false, published: false, createdAt: made.createdAt, tz: 'Africa/Ouagadougou',
      );
      await _pump(tester, EventScreen(events: repo, org: _org, eventId: made.id, open: (u) async {}));
      await tester.tap(find.byKey(const Key('event-info-edit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('samedi 21 novembre 2026 · 10:00'), findsWidgets, reason: 'the card\'s own hour in the form');
      await tester.tap(find.byKey(const Key('event-save')));
      await tester.pumpAndSettle();
      final w = repo.lastUpdate!.startsAt!;
      expect([w.year, w.month, w.day, w.hour, w.minute], [2026, 11, 21, 10, 0], reason: 'the hour as read, on the card\'s clock');
      expect(repo.lastUpdate!.tz, 'Africa/Ouagadougou', reason: 'the card keeps Ouagadougou\'s clock');
      expect(EventsRepository.onZone(w, repo.lastUpdate!.tz).$1, DateTime.utc(2026, 11, 21, 10), reason: 'the same moment saved back');
    });

    testWidgets('« Nouvelle carte »: Ouagadougou\'s clock by default, another zone or the phone\'s on choice', (tester) async {
      EventDraft? got;
      await _pump(tester, Builder(builder: (context) => Scaffold(body: Center(child: TextButton(
          onPressed: () async {
            got = await showModalBottomSheet<EventDraft>(
                context: context, isScrollControlled: true, builder: (_) => const NewEventSheet(org: _org, card: 'come'));
          },
          child: const Text('open'))))));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Fuseau horaire'), findsOneWidget);
      expect(find.text('GMT · Ouagadougou, Abidjan, Dakar, Bamako, Lomé, Accra'), findsOneWidget, reason: 'the default');
      await tester.enterText(find.byKey(const Key('event-title')), 'Inès & Thomas');
      await tester.tap(find.byKey(const Key('event-save')));
      await tester.pumpAndSettle();
      expect(got!.tz, isNull, reason: 'no day, no zone');

      // with a day: the zone goes with it
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('event-title')), 'Inès & Thomas');
      await tester.tap(find.byKey(const Key('event-day')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('event-zone')));
      await tester.pumpAndSettle();
      expect(find.textContaining('L’heure de ce téléphone (GMT'), findsWidgets);
      await tester.tap(find.text('GMT+1 · Niamey, Cotonou, Lagos, Douala, Kinshasa, Libreville').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('event-save')));
      await tester.pumpAndSettle();
      expect(got!.startsAt, isNotNull);
      expect(got!.tz, 'Africa/Lagos');
    });

    testWidgets('« Modifier les infos » on a card saved on a phone\'s US offset: kept, said, changeable', (tester) async {
      final repo = _Events();
      final made = await repo.create(orgId: 'o1', title: 'Elena', kind: 'anniversaire', card: 'anniv',
          startsAt: DateTime(2026, 12, 19, 15), place: 'New York', tz: '-05:00');
      await _pump(tester, EventScreen(events: repo, org: _org, eventId: made.id, open: (u) async {}));
      await tester.tap(find.byKey(const Key('event-info-edit')));
      await tester.pumpAndSettle();
      expect(find.text('Fuseau de la carte (GMT-5)'), findsOneWidget, reason: 'its own zone, said');
      expect(find.textContaining('samedi 19 décembre 2026 · 15:00'), findsWidgets, reason: 'its hour on its clock');
      await tester.tap(find.byKey(const Key('event-save')));
      await tester.pumpAndSettle();
      expect(repo.lastUpdate!.tz, '-05:00', reason: 'kept when untouched');
      expect(EventsRepository.onZone(repo.lastUpdate!.startsAt, repo.lastUpdate!.tz).$1, DateTime.utc(2026, 12, 19, 20));
    });

    testWidgets('« Modifier les infos » on a card: its title, kind, day and place changed from the app', (tester) async {
      final repo = _Events();
      final e = await repo.create(
          orgId: 'o1', title: 'Inès & Thomas', kind: 'mariage', card: 'come',
          startsAt: DateTime(2027, 6, 5, 15), place: 'Villa Serena');
      await _pump(tester, EventScreen(events: repo, org: _org, eventId: e.id, open: (u) async {}));
      await tester.tap(find.byKey(const Key('event-info-edit')));
      await tester.pumpAndSettle();
      expect(find.text('Modifier les infos'), findsWidgets);
      expect(tester.widget<TextField>(find.byKey(const Key('event-title'))).controller!.text, 'Inès & Thomas',
          reason: 'the card\'s own words prefilled');
      expect(find.textContaining('samedi 5 juin 2027'), findsNWidgets(2), reason: 'its day and hour too (the screen behind shows them as well)');
      await tester.enterText(find.byKey(const Key('event-title')), 'Inès & Thomas, enfin');
      await tester.enterText(find.byKey(const Key('event-place')), 'Jardins de Koulouba');
      await tester.tap(find.byKey(const Key('event-save')));
      await tester.pumpAndSettle();
      expect(repo.calls.last, 'update:${e.id}');
      expect(repo.rows.first.title, 'Inès & Thomas, enfin');
      expect(repo.rows.first.place, 'Jardins de Koulouba');
      expect(repo.rows.first.startsAt, DateTime(2027, 6, 5, 15), reason: 'the day and the hour kept when untouched');
      expect(find.text('Jardins de Koulouba'), findsOneWidget, reason: 'the screen re-read');
    });

    testWidgets('« Changer de modèle » on a card: the gallery for it, the current design marked, another chosen',
        (tester) async {
      final repo = _Events();
      final e = await repo.create(
          orgId: 'o1', title: 'Inès & Thomas', kind: 'mariage', card: 'come',
          startsAt: DateTime(2027, 6, 5, 15), place: 'Villa Serena');
      await _pump(tester, EventScreen(events: repo, org: _org, eventId: e.id, open: (u) async {}));
      expect(find.textContaining('modèle Côme'), findsOneWidget);
      await tester.tap(find.byKey(const Key('event-card-change')));
      await tester.pumpAndSettle();
      expect(find.text('Changer de modèle'), findsWidgets);
      expect(find.text('Le modèle de « Inès & Thomas »'), findsOneWidget);
      expect(find.text('Actuel'), findsOneWidget, reason: 'the card\'s design today, marked');
      // The current design cannot be chosen again.
      await tester.tap(find.byKey(const Key('template-come')));
      await tester.pumpAndSettle();
      expect(find.text('Le modèle actuel de cette carte'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const Key('template-use'))).onPressed, isNull);
      Navigator.of(tester.element(find.byKey(const Key('template-use')))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('template-ravello')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('template-use')));
      await tester.pumpAndSettle();
      expect(repo.calls.last, 'card:e1=ravello');
      expect(find.text('Modèle changé'), findsOneWidget);
      expect(find.textContaining('modèle Ravello'), findsOneWidget);
      expect(repo.calls.where((c) => c.startsWith('doc-clear')), isEmpty, reason: 'no Studio version to put aside');
    });

    // The owner: « I changed the design of this card but nothing happened ».
    // The card had been made over in Studio (171): its guests see that,
    // whatever the design says, and the page named a design they did not see.
    testWidgets('a card made over in Studio: its page says so; a new design asks, then puts the Studio version aside',
        (tester) async {
      final repo = _Events();
      final e = await repo.create(
          orgId: 'o1', title: 'Inès & Thomas', kind: 'mariage', card: 'come',
          startsAt: DateTime(2027, 6, 5, 15), place: 'Villa Serena');
      repo.studio(e.id);
      await _pump(tester, EventScreen(events: repo, org: _org, eventId: e.id, open: (u) async {}));
      expect(tester.widget<Text>(find.byKey(const Key('event-look'))).data, 'Mariage · modifiée dans Studio');
      expect(find.textContaining('modèle Côme'), findsNothing, reason: 'not a design the guests do not see');
      await tester.tap(find.byKey(const Key('event-card-change')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('gallery-studio')), findsOneWidget);
      expect(find.text('Actuel'), findsNothing, reason: 'no design is what the guests see');
      await tester.tap(find.byKey(const Key('template-ravello')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('template-use')));
      await tester.pumpAndSettle();
      // Asked first: what goes, what stays, where the Studio version is.
      expect(find.byKey(const Key('design-over-studio')), findsOneWidget);
      expect(find.text('Remplacer la carte modifiée dans Studio ?'), findsOneWidget);
      expect(find.textContaining('Avec « Ravello »'), findsOneWidget);
      expect(find.textContaining('Plus › Versions enregistrées'), findsOneWidget);
      // « Annuler »: nothing changed, the design still to choose.
      await tester.tap(find.byKey(const Key('design-over-studio-no')));
      await tester.pumpAndSettle();
      expect(repo.calls.where((c) => !c.startsWith('create')), isEmpty);
      expect(find.byKey(const Key('template-use')), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const Key('template-use'))).onPressed, isNotNull);
      // « Remplacer »: the design, then the Studio version put aside.
      await tester.tap(find.byKey(const Key('template-use')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('design-over-studio-yes')));
      await tester.pumpAndSettle();
      expect(repo.calls.skip(1), ['card:e1=ravello', 'doc-clear:${e.slug}/${e.editToken}']);
      expect(find.text('Modèle changé'), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('event-look'))).data, 'Mariage · modèle Ravello');
    });

    testWidgets('a card made over in Studio takes back its own design: not « Actuel », chosen, asked', (tester) async {
      final repo = _Events();
      final e = await repo.create(orgId: 'o1', title: 'Inès & Thomas', kind: 'mariage', card: 'come');
      repo.studio(e.id);
      await _pump(tester, TemplatesGalleryScreen(events: repo, org: _org, forEvent: repo.rows.single));
      await tester.tap(find.byKey(const Key('template-come')));
      await tester.pumpAndSettle();
      expect(find.text('Le modèle actuel de cette carte'), findsNothing);
      expect(find.text('Utiliser ce modèle'), findsOneWidget);
      await tester.tap(find.byKey(const Key('template-use')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('design-over-studio-yes')));
      await tester.pumpAndSettle();
      expect(repo.calls.skip(1), ['card:e1=come', 'doc-clear:${e.slug}/${e.editToken}']);
    });

    testWidgets('a design refused by the server (157): the Studio version stays, the refusal said', (tester) async {
      final repo = _Events();
      final e = await repo.create(orgId: 'o1', title: 'Inès & Thomas', kind: 'mariage', card: 'come');
      repo.studio(e.id);
      repo.failCard = Exception('Marakaj Pro : ce modèle est réservé aux entreprises Pro.');
      await _pump(tester, TemplatesGalleryScreen(events: repo, org: _org, forEvent: repo.rows.single));
      await tester.tap(find.byKey(const Key('template-ravello')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('template-use')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('design-over-studio-yes')));
      await tester.pumpAndSettle();
      expect(repo.calls.where((c) => c.startsWith('doc-clear')), isEmpty, reason: 'the guests keep the card they had');
      expect(repo.rows.single.hasDoc, isTrue);
      expect(find.textContaining('Marakaj Pro'), findsOneWidget);
    });

    testWidgets('browsing: « Pour quelle carte ? » says which card was made over in Studio, and asks before replacing it',
        (tester) async {
      final repo = _Events();
      final e = await repo.create(orgId: 'o1', title: 'Inès & Thomas', kind: 'mariage', card: 'come');
      repo.studio(e.id);
      await _pump(tester, TemplatesGalleryScreen(events: repo, org: _org, now: () => DateTime(2026, 10, 31)));
      await tester.tap(find.byKey(const Key('template-come')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('template-use')));
      await tester.pumpAndSettle();
      expect(find.text('Mariage · modifiée dans Studio'), findsOneWidget);
      expect(find.text('Actuel'), findsNothing, reason: 'its design is not what its guests see: it can be chosen');
      await tester.tap(find.byKey(Key('use-card-${e.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('design-over-studio')), findsOneWidget);
      await tester.tap(find.byKey(const Key('design-over-studio-yes')));
      await tester.pumpAndSettle();
      expect(repo.calls.skip(1), ['card:e1=come', 'doc-clear:${e.slug}/${e.editToken}']);
      expect(tester.widget<Text>(find.byKey(const Key('event-look'))).data, 'Mariage · modèle Côme');
    });

    testWidgets('the list of cards: a card made over in Studio says Studio, not a design', (tester) async {
      final repo = _Events();
      final e = await repo.create(orgId: 'o1', title: 'Inès & Thomas', kind: 'mariage', card: 'come');
      await repo.create(orgId: 'o1', title: 'Awa a 30 ans', kind: 'anniversaire', card: 'ravello');
      repo.studio(e.id);
      await _pump(tester, EventsScreen(events: repo, org: _org, now: () => DateTime(2026, 10, 31)));
      expect(find.text('MARIAGE · STUDIO'), findsOneWidget, reason: 'whole on a phone: « modifiée dans Studio » lost its last word');
      expect(find.text('ANNIVERSAIRE · RAVELLO'), findsOneWidget);
    });

    testWidgets('in English: the line, the gallery\'s word and the question', (tester) async {
      final repo = _Events();
      final e = await repo.create(orgId: 'o1', title: 'Inès & Thomas', kind: 'mariage', card: 'come');
      repo.studio(e.id);
      tester.view.physicalSize = const Size(400, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: Strings.localizationsDelegates,
        supportedLocales: Strings.supportedLocales,
        home: EventScreen(events: repo, org: _org, eventId: e.id, open: (u) async {}),
      ));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('event-look'))).data, endsWith(' · edited in Studio'));
      await tester.tap(find.byKey(const Key('event-card-change')));
      await tester.pumpAndSettle();
      expect(find.text('This card was edited in Studio: your guests see that version. A design chosen here replaces it.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('template-ravello')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('template-use')));
      await tester.pumpAndSettle();
      expect(find.text('Replace the card edited in Studio?'), findsOneWidget);
      expect(find.textContaining('With “Ravello”, they will see this design instead'), findsOneWidget);
      expect(find.text('Replace'), findsOneWidget);
    });

    testWidgets('the server refuses: the word, and « Réessayer »', (tester) async {
      final repo = _Events()..failWith = Exception('Réservé aux administrateurs');
      await _pump(tester, EventsScreen(events: repo, org: _org));
      expect(find.textContaining('Réservé aux administrateurs'), findsOneWidget);
      repo.failWith = null;
      await tester.tap(find.text('Réessayer'));
      await tester.pumpAndSettle();
      expect(find.text('Aucune carte pour le moment'), findsOneWidget);
    });
  });

  group('the Événementiel\'s home', () {
    testWidgets('its bar: Cartes, Modèles, Invités, Plus; the cards under it; « Nouvelle carte »', (tester) async {
      final repo = _Events();
      await repo.create(orgId: 'o1', title: 'Inès & Thomas', kind: 'mariage', card: 'come');
      await _pump(tester, EventsHomeScreen(org: _org, events: repo));
      expect(find.text('Awa Événements'), findsOneWidget);
      expect(find.text('Cartes'), findsOneWidget);
      expect(find.text('Modèles'), findsOneWidget);
      expect(find.text('Invités'), findsOneWidget);
      expect(find.text('Plus'), findsOneWidget);
      expect(find.byKey(const Key('event-e1')), findsOneWidget);
      expect(find.byKey(const Key('event-new')), findsOneWidget);
      // No till, no stock, no vitrine on this bar.
      expect(find.text('Vendre'), findsNothing);
      expect(find.text('Stock'), findsNothing);
    });
  });

  group('one card', () {
    testWidgets('preview opens the site with the token; the link copied is the preview\'s until published; publishing; the answers',
        (tester) async {
      final repo = _Events();
      final e = await repo.create(
          orgId: 'o1', title: 'Inès & Thomas', kind: 'mariage', card: 'come',
          startsAt: DateTime(2027, 6, 5, 15), place: 'Villa Serena');
      repo.answers[e.id] = [
        EventRsvp(id: 'r1', name: 'Tanti Rose', people: 2, answer: 'oui', message: 'Avec joie !', extra: const {'diet': 'sans porc'}, createdAt: DateTime(2026, 11, 1)),
        EventRsvp(id: 'r2', name: 'Cousin Malik', people: 1, answer: 'non', message: null, extra: const {}, createdAt: DateTime(2026, 11, 2)),
      ];
      final opened = <Uri>[];
      await _pump(tester, EventScreen(events: repo, org: _org, eventId: e.id, open: (u) async => opened.add(u)));
      expect(find.text('Inès & Thomas'), findsOneWidget);
      expect(find.textContaining('samedi 5 juin 2027'), findsOneWidget);
      expect(find.text('Villa Serena'), findsOneWidget);
      // The answers sit under the buttons and their hints: the list builds them on scroll.
      await tester.scrollUntilVisible(find.text('Réponses des invités · 2'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text('Réponses des invités · 2'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Tanti Rose'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text('Tanti Rose'), findsOneWidget);
      expect(find.textContaining('Vient · 2'), findsOneWidget);
      expect(find.textContaining('diet : sans porc'), findsOneWidget);
      // The second answer sits below the fold: the list builds it on scroll.
      await tester.scrollUntilVisible(find.text('Ne viendra pas'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text('Ne viendra pas'), findsOneWidget);
      await tester.scrollUntilVisible(find.byKey(const Key('event-preview')), -200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('event-preview')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('event-preview')));
      await tester.pumpAndSettle();
      expect(opened, hasLength(1));
      expect(opened.single.path, '/e/${e.slug}');
      expect(opened.single.queryParameters['apercu'], 'f00dbabef00dbabef00dbabe');
      expect(opened.single.queryParameters.containsKey('modifier'), isFalse, reason: 'a look is not an edit');

      // « Modifier la carte » (154): the page's own editor, with the edit token.
      await tester.ensureVisible(find.byKey(const Key('event-edit')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('event-edit')));
      await tester.pumpAndSettle();
      expect(opened, hasLength(2));
      expect(opened.last.path, '/e/${e.slug}');
      expect(opened.last.queryParameters['apercu'], 'f00dbabef00dbabef00dbabe');
      expect(opened.last.queryParameters['modifier'], 'ed17ed17ed17ed17ed17ed17');
      expect(find.textContaining('touchez un texte pour l’écrire'), findsOneWidget);

      // A draft: the copied link is the preview's, and says so.
      expect(find.textContaining('Brouillon : le lien copié est celui de l’aperçu'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('event-published')));
      await tester.tap(find.byKey(const Key('event-published')));
      await tester.pumpAndSettle();
      expect(repo.calls.last, 'publish:${e.id}=true');
      // The note sits above the switches the test scrolled to: back up to it.
      await tester.scrollUntilVisible(find.text('Le lien à envoyer aux invités : la carte est publiée.'), -300,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('Le lien à envoyer aux invités : la carte est publiée.'), findsOneWidget);
      expect(find.text('Publiée'), findsOneWidget);
    });

    testWidgets('the guests\' album (155): the switch, the pictures with their names, one removed', (tester) async {
      final repo = _Events();
      final e = await repo.create(
          orgId: 'o1', title: 'Inès & Thomas', kind: 'mariage', card: 'come',
          startsAt: DateTime(2027, 6, 5, 15), place: 'Villa Serena');
      repo.pictures0.addAll([
        EventPicture(key: 'events/e1/aaaa.jpg', guest: 'Tanti Rose', bytes: 1000, doneAt: DateTime(2027, 6, 5, 16)),
        EventPicture(key: 'events/e1/bbbb.jpg', guest: null, bytes: 1000, doneAt: DateTime(2027, 6, 5, 17)),
      ]);
      await _pump(tester, EventScreen(events: repo, org: _org, eventId: e.id, open: (u) async {}));
      await tester.scrollUntilVisible(find.text('Album des invités · 2'), 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(find.text('Tanti Rose'), findsOneWidget);
      expect(find.text('Un invité'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('picture-remove-events/e1/aaaa.jpg')));
      await tester.tap(find.byKey(const Key('picture-remove-events/e1/aaaa.jpg')));
      await tester.pumpAndSettle();
      expect(find.text('Retirer cette photo ?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
      await tester.pumpAndSettle();
      expect(repo.calls.last, 'remove:events/e1/aaaa.jpg');
      expect(find.text('Album des invités · 1'), findsOneWidget);
      expect(find.text('Tanti Rose'), findsNothing);
      // in the middle of the screen (183: the album's lines below it grew, and
      // a plain ensureVisible left it under the bar)
      await Scrollable.ensureVisible(tester.element(find.byKey(const Key('event-album-on'))), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('event-album-on')));
      await tester.pumpAndSettle();
      expect(repo.calls.last, 'album:${e.id}=false');
    });

    testWidgets('deleting asks, then leaves the page', (tester) async {
      final repo = _Events();
      final e = await repo.create(orgId: 'o1', title: 'Essai', kind: 'gala', card: 'gala');
      await _pump(tester, EventsScreen(events: repo, org: _org));
      await tester.tap(find.byKey(Key('event-${e.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('event-delete')));
      await tester.pumpAndSettle();
      expect(find.text('Supprimer cette carte ?'), findsOneWidget);
      await tester.tap(find.text('Annuler'));
      await tester.pumpAndSettle();
      expect(repo.rows, hasLength(1));
      await tester.tap(find.byKey(const Key('event-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Supprimer').last);
      await tester.pumpAndSettle();
      expect(repo.calls.last, 'delete:${e.id}');
      expect(find.text('Aucune carte pour le moment'), findsOneWidget);
    });
  });

  group('the guests', () {
    testWidgets('every answer across the cards, each under its card; empty, a word', (tester) async {
      final repo = _Events();
      await _pump(tester, GuestsScreen(events: repo, org: _org));
      expect(find.byKey(const Key('guests-empty')), findsOneWidget);
      final a = await repo.create(orgId: 'o1', title: 'Inès & Thomas', kind: 'mariage', card: 'come');
      final b = await repo.create(orgId: 'o1', title: 'Gala des Anciens', kind: 'gala', card: 'anime_lotus_p');
      repo.answers[a.id] = [
        EventRsvp(id: 'r1', name: 'Tanti Rose', people: 2, answer: 'oui', message: null, extra: const {}, createdAt: DateTime(2026, 11, 1)),
      ];
      repo.answers[b.id] = [
        EventRsvp(id: 'r2', name: 'Salif', people: 1, answer: 'non', message: null, extra: const {}, createdAt: DateTime(2026, 11, 2)),
      ];
      // A new screen (its own key): the first one's state would stay.
      await _pump(tester, GuestsScreen(key: const ValueKey('again'), events: repo, org: _org));
      expect(find.text('Réponses des invités · 2'), findsOneWidget);
      expect(find.text('Tanti Rose'), findsOneWidget);
      expect(find.textContaining('Inès & Thomas'), findsOneWidget);
      expect(find.text('Salif'), findsOneWidget);
      expect(find.textContaining('Gala des Anciens'), findsOneWidget);
    });
  });

  group('the repository', () {
    test('the phone\'s offset for the day, as the server takes it', () {
      // A local time: the offset is this machine's for that day — well-formed
      // whatever it is.
      final s = EventsRepository.offsetOf(DateTime(2026, 12, 12, 23));
      expect(s, matches(RegExp(r'^[+-]\d\d:\d\d$')));
      final utc = DateTime.utc(2026, 12, 12, 23);
      expect(EventsRepository.offsetOf(utc), '+00:00');
    });

    test('a card\'s hour is read on its zone\'s clock, never the phone\'s', () {
      // the owner, in New York: a card in Ouagadougou at 15 h was saved on New York's 15 h
      final wall = DateTime(2026, 12, 19, 15);
      expect(EventsRepository.onZone(wall, 'Africa/Ouagadougou'), (DateTime.utc(2026, 12, 19, 15), 'Africa/Ouagadougou'));
      expect(EventsRepository.onZone(wall, 'Africa/Lagos').$1, DateTime.utc(2026, 12, 19, 14), reason: 'GMT+1');
      expect(EventsRepository.onZone(wall, '-05:00').$1, DateTime.utc(2026, 12, 19, 20), reason: 'an offset, as saved by a phone');
      expect(EventsRepository.onZone(wall, null), (wall.toUtc(), EventsRepository.offsetOf(wall)), reason: 'none: the phone\'s, as before');
      expect(EventsRepository.onZone(null, 'Africa/Ouagadougou'), (null, null));
      for (final z in eventZones) {
        expect(eventZoneOffset(z.$1), isNotNull, reason: '${z.$1}: a zone the app reads back');
      }
      expect(gmtLabel(Duration.zero), 'GMT');
      expect(gmtLabel(const Duration(hours: -5)), 'GMT-5');
      expect(gmtLabel(const Duration(hours: 5, minutes: 30)), 'GMT+5:30');
    });

    test('the fifty templates the app knows: fifteen cards, twenty-one layouts, fourteen Premium', () {
      expect(knownTemplates, hasLength(50));
      expect(knownTemplates.where((t) => !t.isAnimated), hasLength(15));
      expect(knownTemplates.where((t) => t.isAnimated && !t.premium), hasLength(21));
      expect(knownTemplates.where((t) => t.premium), hasLength(14));
      expect({for (final t in knownTemplates) t.key}, hasLength(50), reason: 'keys unique');
      expect(eventCardName('rivage'), 'Rivage', reason: 'the three after the owner\'s pictures (160)');
      expect(eventCardName('anime_lotus_p'), 'Étang de lotus');
      expect(eventCardName('anniv'), 'Trente');
      expect(EventTemplate.fromJson(const {'key': 'x', 'family': 'anime', 'name': 'X', 'premium': true}).previewPath(),
          '/cartes/apercu/x.jpg');
    });
  });

  group('Réglages', () {
    test('the ninth card holds the one switch, a flag, in the list the server test pins', () {
      final def = platformSettingDefs.firstWhere((d) => d.key == 'events_public');
      expect(def.type, SettingType.flag);
      expect(def.group, 'events');
      expect(settingCardOf('events_public')?.key, 'evenements');
      // 184's fix: the ticketing switch beside it, appended as in test_batch105's list
      final tickets = platformSettingDefs.firstWhere((d) => d.key == 'events_tickets');
      expect(tickets.type, SettingType.flag);
      expect(settingCardOf('events_tickets')?.key, 'evenements');
      expect(platformSettingDefs.last.key, 'events_tickets', reason: 'appended, as in test_batch105\'s list');
    });

    test('the kinds and the cards: every card belongs to a kind the presets know', () {
      final kinds = {for (final k in eventKinds) k.$1};
      for (final c in eventCards) {
        expect(kinds, contains(c.$3), reason: c.$1);
      }
      expect(eventCards, hasLength(15), reason: "the twelve and the three after the owner's pictures (160)");
      // 166: concerts, festivals and conferences join the ten.
      expect(eventKinds, hasLength(13));
      // The classic cards have words for every kind, the animated ones a
      // type for each: no kind lands on a card that cannot say it.
      final shared = File('web/cartes/shared.js').readAsStringSync();
      final anime = File('web/evenements/index.html').readAsStringSync();
      for (final k in eventKinds) {
        expect(shared, contains('    ${k.$1}: { label:'), reason: 'classic preset for ${k.$1}');
        expect(anime, contains('${k.$1}: \''), reason: 'animated type for ${k.$1}');
      }
    });
  });
}
