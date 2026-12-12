import 'dart:convert' show utf8;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:go_router/go_router.dart';
import '../../core/nav/router.dart' show Routes;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/auth/auth_repository.dart' show AuthRepository;
import '../../core/auth/models.dart' show OrgSummary;
import '../../core/events/events_repository.dart';
import '../../core/events/tickets_repository.dart';
import '../../core/l10n/tr.dart';
import '../../core/notify/bell_room.dart';
import '../../core/theme/kaj_card.dart';
import '../capture/barcode_sheet.dart';
import '../storefront/my_tickets_screens.dart' show cancelledNotice;
import 'street_picture_sheet.dart';
import 'templates_gallery_screen.dart';
import 'tickets_screens.dart';

/// Where the cards live: the site itself on the web (a preview deploy
/// keeps its own address), marakaj.com from the phone apps.
String eventSiteOrigin() => kIsWeb ? Uri.base.origin : 'https://marakaj.com';

/// A page of the site opened from the app (155c): inside the app on a
/// phone — the browser's own tab over the app (Chrome Custom Tabs,
/// SFSafariViewController), with its cookies and accounts, closed by its
/// cross — and a new tab on the web app, which is a browser already.
Future<void> openSitePage(Uri uri) async {
  await launchUrl(
    uri,
    mode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.inAppBrowserView,
    webOnlyWindowName: '_blank',
  );
}

/// What « Nouvelle carte » asks before the design (153): the name, the
/// kind, the day and hour, the place — and the design itself when it was
/// chosen first, from the gallery.
class EventDraft {
  const EventDraft({
    required this.title,
    required this.kind,
    this.startsAt,
    this.place,
    this.card,
    this.tz,
  });

  final String title;
  final String kind;

  /// The day and hour as chosen, on the clock of [tz] (« 15 h » in Ouagadougou).
  final DateTime? startsAt;
  final String? place;
  final String? card;

  /// The card's time zone, chosen with the hour: a zone's name
  /// (« Africa/Ouagadougou ») or an offset (« -05:00 »). Ouagadougou unless
  /// the organiser says otherwise — never silently the phone's (an
  /// organiser in New York made a card in Ouagadougou on New York's hour).
  final String? tz;
}

/// The zones a card may be on (none changes its clock in summer), the
/// first the default. « L'heure de ce téléphone » is added by the form.
const eventZones = <(String, String)>[
  ('Africa/Ouagadougou', 'GMT · Ouagadougou, Abidjan, Dakar, Bamako, Lomé, Accra'),
  ('Africa/Lagos', 'GMT+1 · Niamey, Cotonou, Lagos, Douala, Kinshasa, Libreville'),
  ('Africa/Johannesburg', 'GMT+2 · Kigali, Lubumbashi, Johannesburg'),
  ('Africa/Nairobi', 'GMT+3 · Nairobi, Addis-Abeba'),
];

/// « GMT », « GMT+1 », « GMT-5 », « GMT+5:30 »
String gmtLabel(Duration off) {
  if (off == Duration.zero) return 'GMT';
  final sign = off.isNegative ? '-' : '+';
  final h = off.inHours.abs(), m = off.inMinutes.abs() % 60;
  return 'GMT$sign$h${m == 0 ? '' : ':${m.toString().padLeft(2, '0')}'}';
}

/// « Nouvelle carte », start to finish: the sheet for the words, then the
/// gallery for the design — or the sheet alone when [card] was chosen
/// already — and the card made on the server. Null when the person left.
Future<EventSummary?> startNewCard(
  BuildContext context,
  EventsRepository events,
  OrgSummary org, {
  DateTime Function()? now,
  String? card,
}) async {
  final draft = await showModalBottomSheet<EventDraft>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => NewEventSheet(org: org, now: now, card: card),
  );
  if (draft == null || !context.mounted) return null;
  if (draft.card == null) {
    return Navigator.of(context).push<EventSummary>(MaterialPageRoute(
      builder: (_) => TemplatesGalleryScreen(events: events, org: org, draft: draft, now: now),
    ));
  }
  try {
    return await events.create(
      orgId: org.id,
      title: draft.title,
      kind: draft.kind,
      card: draft.card!,
      startsAt: draft.startsAt,
      place: draft.place,
      tz: draft.tz,
    );
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AuthRepository.describeError(e))));
    }
    return null;
  }
}

/// A guest's WhatsApp as they typed it with their answer (159), as wa.me
/// wants it: digits only, a Burkina number of eight given its code. Null
/// when it is no number.
String? whatsappDigits(Object? raw) {
  if (raw is! String) return null;
  var d = raw.replaceAll(RegExp(r'\D'), '');
  if (d.startsWith('00')) d = d.substring(2);
  if (d.length == 8) d = '226$d';
  return RegExp(r'^\d{10,15}$').hasMatch(d) ? d : null;
}

/// The reminder written for one guest (159): the organiser sends it on
/// WhatsApp the day before, or whenever they like.
String reminderText(BuildContext context, EventSummary e, String guest) {
  final when = e.startsAt == null
      ? ''
      : ' ${DateFormat('EEEE d MMMM', context.trLocale).format(e.startsWall!)} ${context.tr('à')} ${DateFormat('HH:mm').format(e.startsWall!)}';
  final place = e.place == null || e.place!.isEmpty ? '' : ', ${e.place}';
  return context.tr('Bonjour {name}, petit rappel : « {title} », c’est{when}{place}. À très vite !',
      {'name': guest, 'title': e.title, 'when': when, 'place': place});
}

/// Opens an address in the app it belongs to (WhatsApp for wa.me).
/// A picture of Marakaj's gallery (174, 175), on the site.
String streetGalleryUrl(String name) => '${eventSiteOrigin()}/cartes/fetes/$name.jpg';

Future<void> openOutside(Uri uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

/// Événementiel (152, 153): the business's events — each a card with an
/// address for its guests — created here, previewed on the site,
/// published or kept as a draft, and the guests' answers read. The card's
/// words and pictures are edited on the site itself (piece 2). On its own
/// page here; the Événementiel's home draws [EventsList] under its bar.
class EventsScreen extends StatefulWidget {
  const EventsScreen({super.key, required this.events, required this.org, this.now});

  final EventsRepository events;
  final OrgSummary org;

  /// The clock, for the tests.
  final DateTime Function()? now;

  @override
  State<EventsScreen> createState() => _EventsScreenState();
}

class _EventsScreenState extends State<EventsScreen> {
  int _tick = 0;

  Future<void> _create() async {
    final made = await startNewCard(context, widget.events, widget.org, now: widget.now);
    if (made == null || !mounted) return;
    setState(() => _tick++);
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => EventScreen(events: widget.events, org: widget.org, eventId: made.id, first: made),
    ));
    if (mounted) setState(() => _tick++);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('Événements')), actions: const [bellRoom]),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('event-new'),
        onPressed: _create,
        icon: const Icon(Icons.add),
        label: Text(context.tr('Nouvelle carte')),
      ),
      body: EventsList(events: widget.events, org: widget.org, reloadTick: _tick),
    );
  }
}

/// The business's cards, newest first; empty, a word; refused, the word
/// and « Réessayer ». Reloads when [reloadTick] changes.
class EventsList extends StatefulWidget {
  const EventsList({super.key, required this.events, required this.org, this.reloadTick = 0});

  final EventsRepository events;
  final OrgSummary org;
  final int reloadTick;

  @override
  State<EventsList> createState() => _EventsListState();
}

class _EventsListState extends State<EventsList> {
  List<EventSummary> _events = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(EventsList old) {
    super.didUpdateWidget(old);
    if (old.reloadTick != widget.reloadTick) _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.events.list(widget.org.id);
      if (!mounted) return;
      setState(() {
        _events = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = AuthRepository.describeError(e);
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _load, child: Text(context.tr('Réessayer'))),
          ]),
        ),
      );
    }
    if (_events.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.celebration_outlined, size: 48, color: theme.colorScheme.primary),
            const SizedBox(height: 14),
            Text(context.tr('Aucune carte pour le moment'), style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              context.tr(
                  'Un mariage, une dot, un anniversaire, une soirée : créez la carte, envoyez son adresse aux invités, et lisez leurs réponses ici.'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
          ]),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(12, 12, 12, 96 + MediaQuery.viewPaddingOf(context).bottom),
        itemCount: _events.length,
        itemBuilder: (context, i) => _EventTile(
          event: _events[i],
          picture: _events[i].cardPreview == null ? null : widget.events.pictureUrl(_events[i].cardPreview!, width: 200),
          onTap: () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => EventScreen(
                  events: widget.events, org: widget.org, eventId: _events[i].id, first: _events[i]),
            ));
            if (mounted) _load();
          },
        ),
      ),
    );
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile({required this.event, required this.onTap, this.picture});

  final EventSummary event;
  final VoidCallback onTap;

  /// The card's own picture (177), small; null before Studio drew one.
  final String? picture;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final start = event.startsWall;
    final when = start == null
        ? context.tr('Date à fixer')
        : DateFormat('EEE d MMM yyyy · HH:mm', context.trLocale).format(start);
    // « J-8 »: the days left, for a card still to come
    final today = DateTime.now();
    final days = start == null ? null : DateTime(start.year, start.month, start.day).difference(DateTime(today.year, today.month, today.day)).inDays;
    final soon = days != null && days >= 0 && days <= 60;
    // what the guests see: the design's name, or Studio for a card made over
    // there (« modifiée dans Studio » was cut, on a phone, before its last word)
    final eyebrow = '${context.tr(eventKindName(event.kind))} · ${event.hasDoc ? 'Studio' : eventCardName(event.card)}'.toUpperCase();
    final thumb = ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: 66,
        height: 88,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [scheme.primary, Color.lerp(scheme.primary, Colors.black, 0.45)!],
            ),
          ),
          child: Stack(fit: StackFit.expand, children: [
            Center(child: Icon(_kindIcon(event.kind), color: Colors.white.withValues(alpha: 0.9), size: 28)),
            if (picture != null)
              Image.network(
                picture!,
                key: const Key('event-tile-picture'),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
          ]),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: scheme.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('event-${event.id}'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              thumb,
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          eyebrow,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(letterSpacing: 1.3, color: scheme.primary, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _StatusChip(published: event.published, cancelled: event.cancelled),
                  ]),
                  const SizedBox(height: 6),
                  Text(
                    event.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, height: 1.15, letterSpacing: -0.2),
                  ),
                  const SizedBox(height: 8),
                  Row(children: [
                    Icon(Icons.event_outlined, size: 16, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        when,
                        style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ]),
                  if (soon) ...[
                    const SizedBox(height: 8),
                    Container(
                      key: const Key('event-tile-countdown'),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        days == 0 ? context.tr('Aujourd’hui') : context.tr('J-{days}', {'days': days}),
                        style: theme.textTheme.labelMedium?.copyWith(color: scheme.primary, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.published, this.cancelled = false});
  final bool published;

  /// 185: a cancelled event says « Annulé », whatever else.
  final bool cancelled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = cancelled
        ? const Color(0xFFB91C1C)
        : published
            ? const Color(0xFF2E7D4F)
            : scheme.onSurfaceVariant;
    final filled = published || cancelled;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: filled ? color.withValues(alpha: 0.1) : Colors.transparent,
        border: Border.all(color: color.withValues(alpha: filled ? 0.0 : 0.5)),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 5),
        Text(
          cancelled
              ? context.tr('Annulé')
              : published
                  ? context.tr('Publiée')
                  : context.tr('Brouillon'),
          style: theme.textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w700),
        ),
      ]),
    );
  }
}

IconData _kindIcon(String kind) => switch (kind) {
      'anniversaire' => Icons.cake_outlined,
      'bapteme' || 'naissance' => Icons.child_care_outlined,
      'diplome' => Icons.school_outlined,
      'gala' || 'inauguration' || 'retraite' => Icons.business_center_outlined,
      'hommage' => Icons.spa_outlined,
      'concert' => Icons.music_note_outlined,
      'culture' => Icons.theater_comedy_outlined,
      'conference' => Icons.mic_none_outlined,
      _ => Icons.favorite_outline,
    };

/// « Nouvelle carte »: a name, the kind of event, the day and hour, the
/// place. Hands back an [EventDraft]: the design comes next, from the
/// gallery — unless [card] was chosen there first.
class NewEventSheet extends StatefulWidget {
  const NewEventSheet({super.key, required this.org, this.now, this.card, this.initial});

  final OrgSummary org;
  final DateTime Function()? now;

  /// The design chosen before the words (browsing the gallery).
  final String? card;

  /// The card whose facts are changed (157): its own prefilled, « Enregistrer ».
  final EventSummary? initial;

  @override
  State<NewEventSheet> createState() => _NewEventSheetState();
}

class _NewEventSheetState extends State<NewEventSheet> {
  final _title = TextEditingController();
  final _place = TextEditingController();
  String _kind = 'mariage';
  DateTime? _day;
  TimeOfDay _time = const TimeOfDay(hour: 15, minute: 0);

  /// The card's zone (« Africa/Ouagadougou »), or [_phoneZone] for the
  /// phone's own offset, or the card's own when it is none of the list.
  String _zone = eventZones.first.$1;
  static const _phoneZone = 'phone';
  String? _error;

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    if (i == null) return;
    _title.text = i.title;
    _kind = i.kind;
    // on the card's own clock (« 10:00 » in Ouagadougou, not the phone's 05:00)
    final at = i.startsWall;
    if (at != null) {
      _day = DateTime(at.year, at.month, at.day);
      _time = TimeOfDay(hour: at.hour, minute: at.minute);
    }
    _place.text = i.place ?? '';
    final tz = i.tz?.trim();
    // a card of before 152 has no zone: it was read on this phone's clock, so kept on it
    if (tz == null || tz.isEmpty) _zone = _phoneZone;
    if (tz != null && tz.isNotEmpty) {
      final named = eventZones.where((z) => z.$1 == tz).isNotEmpty;
      // « +00:00 », saved by a phone in Ouagadougou: Ouagadougou's
      _zone = named ? tz : (eventZoneOffset(tz) == Duration.zero ? eventZones.first.$1 : tz);
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _place.dispose();
    super.dispose();
  }

  DateTime _now() => (widget.now ?? DateTime.now)();

  Future<void> _pickDay() async {
    final now = _now();
    final d = await showDatePicker(
      context: context,
      initialDate: _day ?? now.add(const Duration(days: 30)),
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 5),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: _time);
    if (!mounted) return;
    setState(() {
      _day = d;
      if (t != null) _time = t;
    });
  }

  void _next() {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = context.tr('Donnez un nom à l’événement : les prénoms, le nom de la fête.'));
      return;
    }
    final starts = _day == null ? null : DateTime(_day!.year, _day!.month, _day!.day, _time.hour, _time.minute);
    Navigator.of(context).pop(EventDraft(
      title: title,
      kind: _kind,
      startsAt: starts,
      place: _place.text.trim().isEmpty ? null : _place.text.trim(),
      card: widget.card,
      tz: starts == null ? null : (_zone == _phoneZone ? EventsRepository.offsetOf(starts) : _zone),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dayText = _day == null
        ? context.tr('Choisir le jour et l’heure')
        : '${DateFormat('EEEE d MMMM yyyy', context.trLocale).format(_day!)} · ${_time.format(context)}';
    final card = widget.card;
    final editing = widget.initial != null;
    return Padding(
      // Above the keyboard, and above the phone's bar at the foot (the
      // owner's screenshot: the button cut under the edge).
      padding: EdgeInsets.fromLTRB(
          20, 16, 20, 20 + MediaQuery.viewInsetsOf(context).bottom + MediaQuery.viewPaddingOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(context.tr(editing ? 'Modifier les infos' : 'Nouvelle carte'), style: theme.textTheme.titleLarge),
            if (card != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  context.tr('Modèle : {name}', {'name': eventCardName(card)}),
                  key: const Key('event-card-chosen'),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            const SizedBox(height: 14),
            TextField(
              key: const Key('event-title'),
              controller: _title,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: context.tr('Nom de l’événement'),
                hintText: context.tr('Inès & Thomas, Les 30 ans de Rokia…'),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: const Key('event-kind'),
              initialValue: _kind,
              isExpanded: true,
              decoration: InputDecoration(labelText: context.tr('Genre d’événement'), border: const OutlineInputBorder()),
              items: [
                for (final k in eventKinds)
                  DropdownMenuItem(value: k.$1, child: Text(context.tr(k.$2), overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) {
                if (v == null) return;
                setState(() => _kind = v);
              },
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('event-day'),
              onPressed: _pickDay,
              icon: const Icon(Icons.event_outlined),
              label: Align(alignment: Alignment.centerLeft, child: Text(dayText)),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: const Key('event-zone'),
              initialValue: _zone,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.tr('Fuseau horaire'),
                helperText: context.tr('L’heure de l’événement, là où il a lieu.'),
                border: const OutlineInputBorder(),
              ),
              items: [
                for (final z in eventZones)
                  DropdownMenuItem(value: z.$1, child: Text(z.$2, overflow: TextOverflow.ellipsis)),
                // the card's own, saved before (« -05:00 »): kept as it was
                if (_zone != _phoneZone && eventZones.where((z) => z.$1 == _zone).isEmpty)
                  DropdownMenuItem(
                      value: _zone,
                      child: Text(
                          context.tr('Fuseau de la carte ({gmt})',
                              {'gmt': eventZoneOffset(_zone) == null ? _zone : gmtLabel(eventZoneOffset(_zone)!)}),
                          overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(
                    value: _phoneZone,
                    child: Text(context.tr('L’heure de ce téléphone ({gmt})', {'gmt': gmtLabel(_now().timeZoneOffset)}),
                        overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) {
                if (v == null) return;
                setState(() => _zone = v);
              },
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('event-place'),
              controller: _place,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: context.tr('Lieu'),
                hintText: context.tr('Jardins de Koulouba, Ouagadougou'),
                border: const OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('event-save'),
              onPressed: _next,
              icon: Icon(editing || card != null ? Icons.check : Icons.arrow_forward),
              label: Text(editing
                  ? context.tr('Enregistrer')
                  : card == null
                      ? context.tr('Choisir le modèle')
                      : context.tr('Créer la carte')),
            ),
          ],
        ),
      ),
    );
  }
}

/// One event: its address for the guests, its preview, published or not,
/// and the answers.
class EventScreen extends StatefulWidget {
  const EventScreen({
    super.key,
    required this.events,
    required this.org,
    required this.eventId,
    this.first,
    this.open,
    this.readText,
  });

  final EventsRepository events;
  final OrgSummary org;
  final String eventId;

  /// What the list already knew, drawn before the server answers.
  final EventSummary? first;

  /// Opens a link (the tests look); the browser by default.
  final Future<void> Function(Uri uri)? open;

  /// Reads a text from the site (the tests answer): the card's message
  /// for WhatsApp, written by the site (`/e/<slug>/message`).
  final Future<String?> Function(Uri uri)? readText;

  @override
  State<EventScreen> createState() => _EventScreenState();
}

class _EventScreenState extends State<EventScreen> {
  EventSummary? _event;
  List<EventRsvp> _rsvps = const [];

  /// The card's « Tableau de bord » (173); null before 173.
  EventStats? _stats;

  /// The guests' album (155): their pictures, newest first.
  List<EventPicture> _pictures = const [];

  /// Ticket sales (161): this business may sell (the server's answer).
  bool _canSell = false;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _event = widget.first;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final e = await widget.events.find(widget.eventId);
      final r = e == null ? const <EventRsvp>[] : await widget.events.rsvps(e.id);
      // The album is read apart: a database before 155 has no album, and
      // the card's page must still open.
      var p = const <EventPicture>[];
      if (e != null) {
        try {
          p = await widget.events.pictures(e.id);
        } catch (_) {
          p = const [];
        }
      }
      final sell = e == null ? false : await widget.events.tickets.allowed(e.orgId);
      // The « Tableau de bord » (173), read apart: a database before 173
      // has none, and the card's page must still open.
      EventStats? st;
      if (e != null) {
        try {
          st = await widget.events.stats(e.id);
        } catch (_) {
          st = null;
        }
      }
      if (!mounted) return;
      setState(() {
        _event = e;
        _rsvps = r;
        _stats = st;
        _pictures = p;
        _canSell = sell;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = AuthRepository.describeError(e);
        _loading = false;
      });
    }
  }

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    try {
      await action();
      await _load();
      if (done != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AuthRepository.describeError(e))));
    }
  }

  /// « Jours pour ajouter les photos » (184): the calendar, from the days
  /// as they stand (the default filled in).
  Future<void> _chooseAlbumDays(EventSummary e) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final opens = e.albumOpens ?? today;
    final closes = e.albumCloses ?? opens.add(const Duration(days: 7));
    final first = (opens.isBefore(today) ? opens : today).subtract(const Duration(days: 365));
    final last = (closes.isAfter(today) ? closes : today).add(const Duration(days: 730));
    final picked = await showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDateRange: DateTimeRange(start: opens, end: closes.isBefore(opens) ? opens : closes),
      helpText: context.tr('Jours pour ajouter les photos'),
      saveText: context.tr('Enregistrer'),
    );
    if (picked == null || !mounted) return;
    await _run(() => widget.events.setAlbumDays(e.id, picked.start, picked.end),
        done: context.tr('Jours des photos enregistrés'));
  }

  /// « Photo sur la rue » (175): the card's own pictures read first (none
  /// before 155), then the choice written.
  Future<void> _chooseStreetPicture(EventSummary e) async {
    var own = const <String>[];
    try {
      own = await widget.events.cardPictures(e.id);
    } catch (_) {
      own = const [];
    }
    if (!mounted) return;
    final picked = await showStreetPictureSheet(
      context,
      current: e.streetPicture,
      kind: e.kind,
      ownKeys: own,
      ownUrl: (k) => widget.events.pictureUrl(k, width: 360),
    );
    if (picked == null || picked.choice == e.streetPicture || !mounted) return;
    await _run(() => widget.events.setStreetPicture(e.id, picked.choice), done: context.tr('Photo sur la rue enregistrée'));
  }

  Future<void> _open(String path) async {
    final uri = Uri.parse('${eventSiteOrigin()}$path');
    final open = widget.open;
    if (open != null) return open(uri);
    await openSitePage(uri);
  }

  /// « Envoyer sur WhatsApp » (the owner: « a better WhatsApp sharing
  /// text »): WhatsApp opened on the card's message — « Vous êtes invités au
  /// mariage de … », the day, the place, what to do, the link — written by
  /// the site, in the card's own French, as the link's preview says it.
  /// Without the site: the link alone (its preview still says it all).
  Future<void> _whatsapp(EventSummary e) async {
    final link = '${eventSiteOrigin()}${e.published ? e.publicPath : e.previewPath}';
    final ask = Uri.parse('${eventSiteOrigin()}/e/${Uri.encodeComponent(e.slug)}/message'
        '${e.published ? '' : '?apercu=${Uri.encodeQueryComponent(e.previewToken)}'}');
    String? text;
    try {
      text = await (widget.readText ?? _readSiteText)(ask);
    } catch (_) {
      text = null;
    }
    if (!mounted) return;
    final words = text == null || text.trim().isEmpty ? link : text;
    await (widget.open ?? openOutside)(Uri.parse('https://wa.me/?text=${Uri.encodeComponent(words)}'));
  }

  static Future<String?> _readSiteText(Uri uri) async {
    final r = await http.get(uri).timeout(const Duration(seconds: 8));
    return r.statusCode == 200 ? utf8.decode(r.bodyBytes) : null;
  }

  Future<void> _copy(String path) async {
    final link = '${eventSiteOrigin()}$path';
    try {
      await Clipboard.setData(ClipboardData(text: link));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('Lien copié'))));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(link)));
    }
  }

  /// « Changer de modèle » (155b): the gallery for this card; back with
  /// true, the page reads the card again.
  /// The guest's arrival (158), marked from the list; the list re-read.
  Future<void> _arrived(EventRsvp r, bool on) async {
    try {
      await widget.events.setArrived(r.id, on);
    } catch (err) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AuthRepository.describeError(err))));
      return;
    }
    await _load();
  }

  Future<void> _editInfo(EventSummary e) async {
    final draft = await showModalBottomSheet<EventDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => NewEventSheet(org: widget.org, initial: e),
    );
    if (draft == null || !mounted) return;
    try {
      // The hour was read and chosen on the card's own clock: back to an instant
      // on that clock, the card's zone kept (it was set to the phone's — a save
      // from Newark moved a card in Ouagadougou to New York's hour).
      // The zone chosen with it (the card's own unless changed).
      await widget.events.update(e.id, title: draft.title, kind: draft.kind, startsAt: draft.startsAt, place: draft.place, tz: draft.tz ?? e.tz);
    } catch (err) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AuthRepository.describeError(err))));
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('Infos enregistrées : la carte les montre à sa prochaine ouverture.'))));
    await _load();
  }

  Future<void> _changeCard(EventSummary e) async {
    final changed = await Navigator.of(context).push<Object>(MaterialPageRoute<Object>(
      builder: (_) => TemplatesGalleryScreen(events: widget.events, org: widget.org, forEvent: e),
    ));
    if (changed == true && mounted) {
      await _load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('Modèle changé'))));
    }
  }

  /// A guest's picture removed (155): the uploads Worker asks the server
  /// as this admin, then drops the bytes; the album no longer shows it.
  Future<void> _removePicture(EventPicture p) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.tr('Retirer cette photo ?')),
        content: Text(context.tr('Elle disparaît de l’album et de la carte.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(context.tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(context.tr('Retirer'))),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await _run(() => widget.events.removePicture(p.key), done: context.tr('Photo retirée'));
  }

  Future<void> _delete() async {
    final e = _event;
    if (e == null) return;
    // 192: a card that sold tickets takes its requests, its tickets and
    // their journal with it (the money stays in the books) — read from the
    // card's requests; said only when there are some.
    var sold = false;
    try {
      sold = (await widget.events.tickets.requests(e.id)).isNotEmpty;
    } catch (_) {}
    if (!mounted) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.tr('Supprimer cette carte ?')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(context.tr('Son adresse ne mènera plus nulle part, et les réponses des invités seront effacées.')),
          if (sold) ...[
            const SizedBox(height: 8),
            Text(context.tr('Les demandes de billets, les billets et leur journal seront effacés aussi ; l’argent reste dans vos comptes.'),
                key: const Key('event-delete-tickets')),
          ],
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(context.tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(context.tr('Supprimer'))),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    try {
      await widget.events.delete(e.id);
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (err) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AuthRepository.describeError(err))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final e = _event;
    return Scaffold(
      appBar: AppBar(
        title: Text(e?.title ?? context.tr('Carte')),
        actions: [
          if (e != null)
            IconButton(
              key: const Key('event-delete'),
              tooltip: context.tr('Supprimer'),
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline),
            ),
          // The page's bell, last on every AppBar (115).
          bellRoom,
        ],
      ),
      body: e == null
          ? Center(
              child: _loading
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error ?? context.tr('Cette carte n’existe plus.'), textAlign: TextAlign.center),
                    ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 40 + MediaQuery.viewPaddingOf(context).bottom),
                children: [
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                    ),
                  // 185: cancelled — said on top, as the guests' card says it
                  if (e.cancelled)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: cancelledNotice(context, e.cancelReason,
                          more: context.tr('Les invités voient « Événement annulé » sur la carte ; les acheteurs et les invités confirmés ont été prévenus dans Marakaj.'),
                          key: const Key('event-cancelled')),
                    ),
                  KajCard(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(
                            child: Text(
                              '${context.tr(eventKindName(e.kind))} · ${cardLookLine(context, e)}',
                              key: const Key('event-look'),
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                          _StatusChip(published: e.published, cancelled: e.cancelled),
                        ]),
                        const SizedBox(height: 8),
                        Text(
                          e.startsAt == null
                              ? context.tr('Date à fixer')
                              : DateFormat('EEEE d MMMM yyyy · HH:mm', context.trLocale).format(e.startsWall!),
                          style: theme.textTheme.titleMedium,
                        ),
                        if (e.place != null && e.place!.isNotEmpty) Text(e.place!, style: theme.textTheme.bodyMedium),
                        const SizedBox(height: 14),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          // The card's own editor (154): the words and the
                          // pictures, touched on the page, saved to the server.
                          if (e.editPath != null)
                            FilledButton.icon(
                              key: const Key('event-edit'),
                              onPressed: () => _open(e.editPath!),
                              icon: const Icon(Icons.edit_outlined),
                              label: Text(context.tr('Modifier la carte')),
                            ),
                          (e.editPath == null ? FilledButton.icon : OutlinedButton.icon)(
                            key: const Key('event-preview'),
                            onPressed: () => _open(e.previewPath),
                            icon: const Icon(Icons.visibility_outlined),
                            // « l'invitation », not « la carte »: in English that read « See the map »
                            label: Text(context.tr('Voir l’invitation')),
                          ),
                          OutlinedButton.icon(
                            key: const Key('event-copy'),
                            onPressed: () => _copy(e.published ? e.publicPath : e.previewPath),
                            icon: const Icon(Icons.link),
                            label: Text(context.tr('Copier le lien')),
                          ),
                          if (!e.cancelled)
                            OutlinedButton.icon(
                              key: const Key('event-whatsapp'),
                              onPressed: () => _whatsapp(e),
                              icon: const Icon(Icons.send_outlined),
                              label: Text(context.tr('Envoyer sur WhatsApp')),
                            ),
                          // The card's facts (157): the title, the kind, the
                          // day and the hour, the place — changed here; the
                          // card shows them at its next opening.
                          OutlinedButton.icon(
                            key: const Key('event-info-edit'),
                            onPressed: () => _editInfo(e),
                            icon: const Icon(Icons.tune),
                            label: Text(context.tr('Modifier les infos')),
                          ),
                          // Another design for this card (155b): the gallery,
                          // its words, day and place kept.
                          OutlinedButton.icon(
                            key: const Key('event-card-change'),
                            onPressed: () => _changeCard(e),
                            icon: const Icon(Icons.auto_awesome_outlined),
                            label: Text(context.tr('Changer de modèle')),
                          ),
                        ]),
                        const SizedBox(height: 6),
                        if (e.editPath != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              context.tr(
                                  'Sur la carte : touchez un texte pour l’écrire, une photo pour la remplacer, glissez-la pour la recadrer, puis « Enregistrer ».'),
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        Text(
                          e.published
                              ? context.tr('Le lien à envoyer aux invités : la carte est publiée.')
                              : context.tr(
                                  'Brouillon : le lien copié est celui de l’aperçu, qui ouvre la carte avant sa publication. Publiez-la pour l’adresse courte à envoyer aux invités.'),
                          style: theme.textTheme.bodySmall,
                        ),
                      ]),
                    ),
                  ),
                  if (_stats != null) ...[
                    const SizedBox(height: 12),
                    EventDashboard(stats: _stats!, published: e.published),
                  ],
                  const SizedBox(height: 12),
                  KajCard(
                    child: Column(children: [
                      SwitchListTile(
                        key: const Key('event-published'),
                        title: Text(context.tr('Carte publiée')),
                        subtitle: Text(context.tr('Visible par toute personne qui a le lien.')),
                        value: e.published,
                        onChanged: (v) => _run(() => widget.events.publish(e.id, v),
                            done: v ? context.tr('Carte publiée') : context.tr('Carte remise en brouillon')),
                      ),
                      SwitchListTile(
                        key: const Key('event-rsvp-on'),
                        title: Text(context.tr('Réponses ouvertes')),
                        subtitle: Text(context.tr('Les invités peuvent répondre sur la carte.')),
                        value: e.rsvpOn,
                        onChanged: (v) => _run(() => widget.events.setRsvpOn(e.id, v)),
                      ),
                      // Public or private (162): on the street's
                      // « Événements », or only for those with the link.
                      SwitchListTile(
                        key: const Key('event-listed'),
                        title: Text(context.tr('Événement public')),
                        subtitle: Text(e.published
                            ? context.tr('Dans « Événements » sur la rue de Marakaj, jusqu’à sa fin. Sinon, seuls ceux qui ont le lien le voient.')
                            : context.tr('Publiez d’abord la carte.')),
                        value: e.listed && e.published,
                        onChanged: !e.published || e.startsAt == null
                            ? null
                            : (v) => _run(() => widget.events.setListed(e.id, v),
                                done: v ? context.tr('Sur la rue, dans « Événements »') : context.tr('Retiré de la rue')),
                      ),
                      // The event's picture on the street (175): the
                      // organiser's own, a gallery picture, or automatic.
                      if (e.listed && e.published)
                        ListTile(
                          key: const Key('event-street-picture'),
                          leading: const Icon(Icons.image_outlined),
                          title: Text(context.tr('Photo sur la rue')),
                          subtitle: Text(streetPictureLabel(context, e.streetPicture)),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _chooseStreetPicture(e),
                        ),
                      // The guests' album (155): open, the card takes their
                      // pictures; closed, it says so and takes none.
                      // Marakaj Pro's since 182 (each photo is kept, at a cost).
                      SwitchListTile(
                        key: const Key('event-album-on'),
                        title: Text(context.tr('Album des invités ouvert')),
                        subtitle: Text(widget.org.isPro || e.albumOn
                            ? context.tr('Les invités confirmés déposent leurs photos avec Marakaj ; elles arrivent ici et sur la carte.')
                            : context.tr('Marakaj Pro : les invités confirmés déposent leurs photos avec Marakaj ; elles arrivent ici et sur la carte.')),
                        secondary: widget.org.isPro || e.albumOn ? null : const Icon(Icons.workspace_premium_outlined),
                        // an album already open (the server let it) stays as it is
                        value: e.albumOn,
                        onChanged: (v) => widget.org.isPro || !v
                            ? _run(() => widget.events.setAlbumOn(e.id, v))
                            : GoRouter.of(context).push(Routes.inside(widget.org.id, 'kaj-pro')),
                      ),
                      // The album's rules: since 183 the five per guest are the
                      // rule itself — the guests who confirmed their presence,
                      // counted by account — and no longer a switch (164's).
                      if (e.albumOn) ...[
                        ListTile(
                          key: const Key('event-album-guests'),
                          leading: const Icon(Icons.photo_library_outlined),
                          title: Text(context.tr('Les invités confirmés ajoutent jusqu’à 5 photos chacun')),
                          subtitle: Text(context.tr('Sur la carte, « Confirmer ma présence » ; puis « Mes invitations » dans Marakaj. Tout le monde voit l’album et télécharge les photos.')),
                        ),
                        // The days (184): by default the event's and the
                        // seven after, on the card's clock; the organiser's own.
                        ListTile(
                          key: const Key('event-album-days'),
                          leading: const Icon(Icons.date_range_outlined),
                          title: Text(context.tr('Jours pour ajouter les photos')),
                          subtitle: Text(albumDaysLabel(context, e)),
                          trailing: e.albumFrom != null || e.albumUntil != null
                              ? IconButton(
                                  key: const Key('event-album-days-reset'),
                                  tooltip: context.tr('Revenir au réglage par défaut'),
                                  icon: const Icon(Icons.restart_alt),
                                  onPressed: () => _run(() => widget.events.setAlbumDays(e.id, null, null),
                                      done: context.tr('Le jour de l’événement et les 7 jours suivants')),
                                )
                              : const Icon(Icons.chevron_right),
                          onTap: () => _chooseAlbumDays(e),
                        ),
                        SwitchListTile(
                          key: const Key('event-album-review'),
                          title: Text(context.tr('Photos visibles après validation')),
                          subtitle: Text(context.tr('Vous validez chaque photo avant que les invités la voient.')),
                          value: e.albumReview,
                          onChanged: (v) => _run(() => widget.events.setAlbumRules(e.id, review: v)),
                        ),
                      ],
                    ]),
                  ),
                  if (_canSell) ...[
                    const SizedBox(height: 12),
                    TicketsCard(tickets: widget.events.tickets, event: e, open: widget.open, changed: _load),
                  ],
                  const SizedBox(height: 18),
                  Text(
                    '${context.tr('Réponses des invités')} · ${_rsvps.length}',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  if (_rsvps.isEmpty)
                    Text(context.tr('Personne n’a encore répondu.'), style: theme.textTheme.bodyMedium)
                  else
                    for (final r in _rsvps)
                      RsvpTile(
                        rsvp: r,
                        onArrived: (on) => _arrived(r, on),
                        remind: (text: () => reminderText(context, e, r.name), open: widget.open ?? openOutside),
                      ),
                  const SizedBox(height: 18),
                  Text(
                    '${context.tr('Album des invités')} · ${_pictures.length}',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  if (_pictures.isEmpty)
                    Text(context.tr('Aucune photo d’invité pour le moment.'), style: theme.textTheme.bodyMedium)
                  else
                    GridView.count(
                      crossAxisCount: 3,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 6,
                      crossAxisSpacing: 6,
                      children: [
                        for (final p in _pictures)
                          _PictureTile(
                            key: ValueKey(p.key),
                            picture: p,
                            url: widget.events.pictureUrl(p.key),
                            onRemove: () => _removePicture(p),
                            onApprove: () => _run(() => widget.events.approvePicture(p.key), done: context.tr('Photo validée')),
                          ),
                      ],
                    ),
                ],
              ),
            ),
    );
  }
}

/// One of the guests' pictures (155): its small copy, the name under it,
/// and the cross that removes it.
class _PictureTile extends StatelessWidget {
  const _PictureTile({super.key, required this.picture, required this.url, required this.onRemove, this.onApprove});

  final EventPicture picture;

  /// The organiser's yes (164), on a picture still waiting for it.
  final VoidCallback? onApprove;

  /// The small copy's address, or null without an uploads Worker.
  final String? url;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final blank = ColoredBox(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Icon(Icons.photo_outlined, color: theme.colorScheme.onSurfaceVariant),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Stack(fit: StackFit.expand, children: [
        if (url == null)
          blank
        else
          Image.network(url!, fit: BoxFit.cover, errorBuilder: (_, _, _) => blank),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            padding: const EdgeInsets.fromLTRB(6, 10, 6, 4),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, Colors.black54],
              ),
            ),
            child: Text(
              picture.guest ?? context.tr('Un invité'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: Colors.white),
            ),
          ),
        ),
        Positioned(
          top: 0,
          right: 0,
          child: IconButton(
            key: Key('picture-remove-${picture.key}'),
            tooltip: context.tr('Retirer'),
            onPressed: onRemove,
            visualDensity: VisualDensity.compact,
            style: IconButton.styleFrom(backgroundColor: Colors.black38, foregroundColor: Colors.white),
            icon: const Icon(Icons.close, size: 18),
          ),
        ),
        if (!picture.approved && onApprove != null)
          Positioned(
            top: 0,
            left: 0,
            child: TextButton.icon(
              key: Key('picture-approve-${picture.key}'),
              onPressed: onApprove,
              style: TextButton.styleFrom(
                backgroundColor: Colors.black54,
                foregroundColor: Colors.white,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              icon: const Icon(Icons.check, size: 16),
              label: Text(context.tr('Valider'), style: const TextStyle(fontSize: 12)),
            ),
          ),
      ]),
    );
  }
}

/// A guest's answer: who, came or not or a word, what they added.
class RsvpTile extends StatelessWidget {
  const RsvpTile({super.key, required this.rsvp, this.cardTitle, this.onArrived, this.remind});

  final EventRsvp rsvp;

  /// The organiser's mark (158): the guest arrived, or not after all.
  final Future<void> Function(bool on)? onArrived;

  /// The reminder (159): the words to send this guest, and how to open
  /// WhatsApp with them — when the guest left a number.
  final ({String Function() text, Future<void> Function(Uri uri) open})? remind;

  /// The card answered, when the list spans several (« Invités »).
  final String? cardTitle;

  @override
  Widget build(BuildContext context) {
    final r = rsvp;
    final lines = [
      if (cardTitle != null && cardTitle!.isNotEmpty) cardTitle!,
      switch (r.answer) {
        'non' => context.tr('Ne viendra pas'),
        'mot' => context.tr('Un mot'),
        _ => '${context.tr('Vient')} · ${r.people}',
      },
      if (r.message != null && r.message!.isNotEmpty) r.message!,
      // a confirmation with Marakaj (183): the account's name above, its number below
      if (r.extra['account'] == true) context.tr('Présence confirmée avec Marakaj'),
      for (final x in r.extra.entries)
        if (!const {'answers', 'account', 'preview'}.contains(x.key) && '${x.value}'.isNotEmpty)
          '${x.key == 'whatsapp' ? 'WhatsApp' : x.key} : ${x.value}',
      // the answers to the card's questions (173), in their order
      if (r.extra['answers'] is List)
        for (final (i, a) in (r.extra['answers'] as List).indexed)
          if ('${a ?? ''}'.trim().isNotEmpty) '${context.tr('Réponse {n}', {'n': i + 1})} : $a',
      if (r.arrivedAt != null) context.tr('Arrivé à {time}', {'time': DateFormat('HH:mm').format(r.arrivedAt!)}),
    ];
    final arrival = r.answer == 'oui' && onArrived != null;
    final wa = remind == null ? null : whatsappDigits(r.extra['whatsapp']);
    return KajCard(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(switch (r.answer) {
          'non' => Icons.cancel_outlined,
          'mot' => Icons.chat_bubble_outline,
          _ => Icons.check_circle_outline,
        }),
        title: Text(r.name),
        subtitle: Text(lines.join('\n')),
        isThreeLine: lines.length > 1,
        trailing: !arrival && wa == null
            ? null
            : Row(mainAxisSize: MainAxisSize.min, children: [
                if (wa != null)
                  IconButton(
                    key: Key('rsvp-whatsapp-${r.id}'),
                    tooltip: context.tr('Rappeler sur WhatsApp'),
                    icon: const Icon(Icons.chat_outlined),
                    onPressed: () => remind!.open(
                        Uri.parse('https://wa.me/$wa?text=${Uri.encodeComponent(remind!.text())}')),
                  ),
                if (arrival)
                  FilterChip(
                    key: Key('rsvp-arrived-${r.id}'),
                    label: Text(r.arrivedAt == null ? context.tr('Présent') : context.tr('Arrivé')),
                    selected: r.arrivedAt != null,
                    onSelected: (v) => onArrived!(v),
                  ),
              ]),
      ),
    );
  }
}

/// « Invités » (153): every answer across the business's cards, newest
/// first, each under its card's name.
class GuestsScreen extends StatefulWidget {
  const GuestsScreen({super.key, required this.events, required this.org, this.embedded = false});

  final EventsRepository events;
  final OrgSummary org;

  /// Drawn inside the home (its bar around it): no AppBar.
  final bool embedded;

  @override
  State<GuestsScreen> createState() => _GuestsScreenState();
}

class _GuestsScreenState extends State<GuestsScreen> {
  List<EventRsvp> _rsvps = const [];

  /// The business's cards by id (159): the reminder names the day and the place.
  Map<String, EventSummary> _cards = const {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.events.allRsvps(widget.org.id);
      final cards = await widget.events.list(widget.org.id);
      if (!mounted) return;
      setState(() {
        _rsvps = list;
        _cards = {for (final c in cards) c.id: c};
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = AuthRepository.describeError(e);
        _loading = false;
      });
    }
  }

  Future<void> _arrived(EventRsvp r, bool on) async {
    try {
      await widget.events.setArrived(r.id, on);
    } catch (err) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AuthRepository.describeError(err))));
      return;
    }
    await _load();
  }

  /// At the door (158, 161): a ticket's QR scanned with the phone and
  /// checked — since 183 the guests have no QR card of their own (a card of
  /// before still marks its guest arrived, so the scanner says « billet »).
  Future<void> _scan() async {
    final text = await BarcodeSheet.scan(context, title: context.tr('Scanner un billet'), qr: true);
    if (!mounted || text == null) return;
    await _arrivedFromPass(text);
  }

  Future<void> _arrivedFromPass(String text) async {
    final id = EventsRepository.passIdFrom(text);
    final messenger = ScaffoldMessenger.of(context);
    // A ticket (161), not a guest's card: checked at the door the same.
    final ticket = TicketsRepository.ticketIdFrom(text);
    if (ticket != null) {
      try {
        final r = await widget.events.tickets.scan(ticket);
        if (!mounted) return;
        messenger.showSnackBar(SnackBar(
          content: Text(switch (r.result) {
            'valid' => context.tr('Billet valide : {name} · {type}', {'name': r.holder, 'type': r.type}),
            'used' => context.tr('Billet déjà utilisé : {name}', {'name': r.holder}),
            'void' => context.tr('Billet annulé'),
            _ => context.tr('Billet inconnu'),
          }),
        ));
      } catch (e) {
        if (mounted) messenger.showSnackBar(SnackBar(content: Text(AuthRepository.describeError(e))));
      }
      return;
    }
    if (id == null) {
      messenger.showSnackBar(SnackBar(content: Text(context.tr('Ce code n’est pas une carte d’invité.'))));
      return;
    }
    final r = _rsvps.where((x) => x.id == id).firstOrNull;
    if (r == null) {
      messenger.showSnackBar(SnackBar(content: Text(context.tr('Carte d’invité inconnue : pas une réponse de vos cartes.'))));
      return;
    }
    await _arrived(r, true);
    if (!mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(context.tr('{name} : arrivé·e.', {'name': r.name}))));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = _loading
        ? const Center(child: CircularProgressIndicator())
        : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    OutlinedButton(onPressed: _load, child: Text(context.tr('Réessayer'))),
                  ]),
                ),
              )
            : _rsvps.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.people_outline, size: 48, color: theme.colorScheme.primary),
                        const SizedBox(height: 14),
                        Text(context.tr('Aucune réponse pour le moment'),
                            key: const Key('guests-empty'), style: theme.textTheme.titleMedium),
                        const SizedBox(height: 8),
                        Text(
                          context.tr('Les réponses de toutes vos cartes, les plus récentes d’abord.'),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ]),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(12, 12, 12, 24 + MediaQuery.viewPaddingOf(context).bottom),
                      children: [
                        // The door (161): a ticket scanned (a guest's card of before too).
                        OutlinedButton.icon(
                          key: const Key('guests-scan'),
                          onPressed: _scan,
                          icon: const Icon(Icons.qr_code_scanner),
                          label: Text(context.tr('Scanner un billet')),
                        ),
                        const SizedBox(height: 10),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                          child: Text('${context.tr('Réponses des invités')} · ${_rsvps.length}',
                              style: theme.textTheme.titleMedium),
                        ),
                        for (final r in _rsvps)
                          RsvpTile(
                            rsvp: r,
                            cardTitle: r.eventTitle,
                            onArrived: (on) => _arrived(r, on),
                            remind: _cards[r.eventId] == null
                                ? null
                                : (text: () => reminderText(context, _cards[r.eventId]!, r.name), open: openOutside),
                          ),
                      ],
                    ),
                  );
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('Invités')), actions: const [bellRoom]),
      body: body,
    );
  }
}

/// The card's « Tableau de bord » (173): how many people opened it (one a
/// day each, robots left out), shared it from the card, and answered — the
/// last fourteen days drawn as bars.
class EventDashboard extends StatelessWidget {
  const EventDashboard({super.key, required this.stats, required this.published});

  final EventStats stats;
  final bool published;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day).subtract(const Duration(days: 13));
    final byDay = {for (final d in stats.days) DateTime(d.day.year, d.day.month, d.day.day): d.views};
    final bars = [for (var i = 0; i < 14; i++) byDay[start.add(Duration(days: i))] ?? 0];
    final top = bars.fold<int>(1, (a, b) => b > a ? b : a);
    Widget figure(String key, int n, String label) => Expanded(
          child: Column(children: [
            Text('$n', key: Key(key), style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
            Text(label, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
          ]),
        );
    return KajCard(
      key: const Key('event-dashboard'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(context.tr('Tableau de bord'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            figure('dash-views', stats.views, context.tr('Ouvertures')),
            figure('dash-shares', stats.shares, context.tr('Partages')),
            figure('dash-people', stats.people, context.tr('Personnes attendues')),
          ]),
          const SizedBox(height: 14),
          Semantics(
            label: context.tr('Ouvertures des quatorze derniers jours'),
            child: SizedBox(
              height: 56,
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                for (final v in bars)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Container(
                        height: v == 0 ? 3 : 6 + 50 * v / top,
                        decoration: BoxDecoration(
                          color: v == 0 ? theme.colorScheme.outlineVariant : theme.colorScheme.primary,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            published
                ? (stats.words == 1
                    ? context.tr('{yes} oui · {no} non · 1 mot. Une personne compte une fois par jour ; les aperçus de liens ne comptent pas.',
                        {'yes': stats.yes, 'no': stats.no})
                    : context.tr('{yes} oui · {no} non · {words} mots. Une personne compte une fois par jour ; les aperçus de liens ne comptent pas.',
                        {'yes': stats.yes, 'no': stats.no, 'words': stats.words}))
                : context.tr('Les ouvertures se comptent une fois la carte publiée.'),
            style: theme.textTheme.bodySmall,
          ),
        ]),
      ),
    );
  }
}


/// The album's days in words (184): « Du samedi 21 novembre au samedi 28
/// novembre », and « (par défaut) » when the organiser set none.
String albumDaysLabel(BuildContext context, EventSummary e) {
  final opens = e.albumOpens;
  final closes = e.albumCloses;
  if (opens == null || closes == null) {
    return context.tr('Tous les jours : la carte n’a pas de date.');
  }
  String day(DateTime d) => DateFormat('EEEE d MMMM', context.trLocale).format(d);
  final span = context.tr('Du {from} au {until}', {'from': day(opens), 'until': day(closes)});
  return e.albumFrom == null && e.albumUntil == null
      ? '$span — ${context.tr('par défaut : le jour de l’événement et les 7 jours suivants')}'
      : span;
}
