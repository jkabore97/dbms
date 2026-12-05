import 'dart:async';

import '../events/events_access.dart' show eventsShownFor;
import '../notify/notifications_screen.dart' show ShopperBell;
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/capture/capture_repository.dart';
import '../../core/format/money.dart';
import '../../core/format/money_text.dart';
import '../../core/nav/router.dart';
import '../../core/theme/mara_mark.dart';
import '../../core/theme/motion.dart';
import '../../core/nav/session.dart';
import '../admin/admin_pill.dart';
import '../../core/storefront/hidden_vitrines.dart';
import '../../core/storefront/storefront_repository.dart';
import '../../core/shopper/shopper_repository.dart';
import '../shopper/follow_heart.dart';
import 'directory_map.dart' deferred as street_map;
import 'lazy_photo.dart';
import 'shop_skeleton.dart';
import 'open_badge.dart';
import 'street_events.dart';
import 'my_tickets_screens.dart';
import '../../core/events/my_tickets.dart';
import '../../core/events/invitations_repository.dart';
import 'my_invitations_screen.dart';
import 'shop_style.dart';
import 'package:kaj_app/core/l10n/tr.dart';

/// The front door: every open vitrine, the articles à la une, a map with the
/// shops on it, and one way in for whoever is holding the phone.
///
/// A stranger lands here first (the router sends a signed-out visit to this
/// page, not to a gate) and sees the shops, the paid spots, and "Se
/// connecter". A signed-in shopper with no business of their own lands here
/// too, with a small account menu: their profile, the way to become a
/// seller, the way out. A shop owner passing through finds their businesses
/// behind the same icon. Nothing on the page needs an account to look.
///
/// Ouagadougou has no street addresses a stranger can follow, which is why
/// the pin matters: "près de moi" asks the phone where it is once, the
/// directory comes back nearest first, and every pin on the map carries the
/// shop's name and hands over an itinerary to the maps app the phone
/// already has. The map is OpenStreetMap through flutter_map — no key, no
/// bill; the directions are Google's, by link, for the same reason.
/// The accounts « Vous êtes ici pour… » was looked up for in this run
/// (134): the server is asked once a run, the question shown once.
final Set<String> _arrivalLooked = {};

@visibleForTesting
void forgetStreetArrival() => _arrivalLooked.clear();

/// The street's first words (the owner, in place of the slogan): « Bonjour »
/// until six in the evening, « Bonsoir » after (and before five in the
/// morning); in English, good morning, afternoon or evening.
String streetGreeting(BuildContext context, DateTime now) {
  final h = now.hour;
  final evening = h >= 18 || h < 5;
  if (context.trLanguage == 'en') {
    return evening ? 'Good evening' : (h < 12 ? 'Good morning' : 'Good afternoon');
  }
  return evening ? context.tr('Bonsoir') : context.tr('Bonjour');
}

class DirectoryScreen extends StatefulWidget {
  const DirectoryScreen({
    super.key,
    required this.storefront,
    required this.capture,
    required this.session,
    this.shopper,
    this.tickets,
    this.invitations,
  });

  final StorefrontRepository storefront;

  /// The buyer's tickets on this phone (part 4): the slim bar over the
  /// street. Null: no bar.
  final MyTicketsStore? tickets;

  /// The cards this account confirmed (183): their slim bar, under the
  /// tickets'. Null, or signed out: no bar.
  final InvitationsRepository? invitations;

  /// The shopper's follows (113), for the ♥ on each card. Null: no hearts.
  final ShopperRepository? shopper;

  /// For the featured photos, served publicly by the uploads Worker per key.
  final CaptureRepository capture;

  /// Who is holding the phone, if anyone: decides what the account corner
  /// offers. Listened to, so signing in or out repaints it.
  final SessionController session;

  @override
  State<DirectoryScreen> createState() => _DirectoryScreenState();
}

class _DirectoryScreenState extends State<DirectoryScreen> {
  List<DirectoryEntry> _entries = const [];

  /// Three articles per shop for the cards (070). Loaded after the list and
  /// never in its way: a card without previews still names the shop.
  Map<String, List<ShopPreview>> _previews = const {};
  List<FeaturedItem> _featured = const [];

  /// The shops paying for the top of the list right now (071).
  Set<String> _spotlights = const {};

  /// The vitrines d'exemple (094): after the real shops, « Pas à proximité ».
  Set<String> _showcases = const {};
  bool _loading = true;
  bool _locating = false;
  String? _error;

  /// Where the shopper is, once they said so. Null until "près de moi".
  LatLng? _here;

  /// Where the phone is, read without asking (144): only when location was
  /// already allowed for Mara. It places the paid spots — shown only around
  /// their business — and changes nothing else: the list keeps its order
  /// until « près de moi ».
  LatLng? _quiet;

  /// Ouagadougou's centre: where the map opens with nothing better to show.
  static const _ouaga = LatLng(12.3714, -1.5197);

  // The search across every window (059). `_query` is the trimmed text the
  // hits answer; while it is two letters or more the results replace the
  // street. The stamp drops an answer that arrives after a newer question.
  final TextEditingController _search = TextEditingController();
  Timer? _debounce;
  int _searchStamp = 0;
  String _query = '';
  List<ProductHit> _hits = const [];
  bool _hunting = false;

  /// The vitrines hidden on this device (batch 150): out of the list, the
  /// map, « À la une », the search and the paid spots.
  late final HiddenVitrines _hiddenStore = HiddenVitrines(widget.session.db);
  Set<String> _hidden = const {};

  /// A change on this device, or the first read landing: what is known now.
  void _onHiddenChanged() {
    final hidden = _hiddenStore.known ?? const <String>{};
    if (mounted && !setEquals(hidden, _hidden)) setState(() => _hidden = hidden);
  }

  List<DirectoryEntry> get _shownEntries =>
      _hidden.isEmpty ? _entries : [for (final e in _entries) if (!_hidden.contains(e.slug)) e];
  List<FeaturedItem> get _shownFeatured =>
      _hidden.isEmpty ? _featured : [for (final f in _featured) if (!_hidden.contains(f.shopSlug)) f];
  List<ProductHit> get _shownHits =>
      _hidden.isEmpty ? _hits : [for (final h in _hits) if (!_hidden.contains(h.shopSlug)) h];

  Future<void> _openHidden() async {
    await context.push(Routes.hiddenVitrines);
    _onHiddenChanged();
  }

  /// The ♥ on the cards (113): known once the shopper is signed in.
  late final Follows _follows = Follows(widget.shopper);
  bool? _signedIn;

  void _onSession() {
    final phase = widget.session.phase;
    if (phase == SessionPhase.noOrg) unawaited(_maybeAskArrival());
    final inside = phase == SessionPhase.noOrg ||
        phase == SessionPhase.picking ||
        phase == SessionPhase.ready;
    if (inside == _signedIn) return;
    _signedIn = inside;
    unawaited(_follows.load());
  }

  /// The invite card closed on this device (134): it stays closed here.
  bool _inviteClosed = true;
  static const inviteClosedKey = 'street_invite_closed';

  Future<void> _readInvite() async {
    var closed = false;
    try {
      closed = await widget.session.db.readPref(inviteClosedKey) == '1';
    } catch (_) {}
    if (mounted) setState(() => _inviteClosed = closed);
  }

  Future<void> _closeInvite() async {
    setState(() => _inviteClosed = true);
    try {
      await widget.session.db.writePref(inviteClosedKey, '1');
    } catch (_) {}
  }

  /// « Vous êtes ici pour… » (134): once per account, for somebody signed
  /// in with no business — the server says whether it was answered
  /// (arrival_pending, 131). No server, or a database before 131: nothing.
  Future<void> _maybeAskArrival() async {
    final shopper = widget.shopper;
    final who = widget.session.identity?.userId ?? widget.session.auth.currentUser?.id;
    if (shopper == null || who == null || !_arrivalLooked.add(who)) return;
    final pending = await shopper.arrivalPending();
    if (!pending || !mounted) return;
    if (widget.session.phase != SessionPhase.noOrg) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    context.push(Routes.arrival);
  }

  /// « Créer mon activité » from the card: straight to the form — signed
  /// out, through sign-in first, which gives the form back (the router
  /// keeps where the person was going).
  void _create() => widget.session.phase == SessionPhase.signedOut
      ? context.go(Routes.createBusiness)
      : context.push(Routes.createBusiness);

  @override
  void initState() {
    super.initState();
    _readInvite();
    HiddenVitrines.changes.addListener(_onHiddenChanged);
    _load();
    unawaited(_quietPosition());
    widget.session.addListener(_onSession);
    _onSession();
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSession);
    HiddenVitrines.changes.removeListener(_onHiddenChanged);
    _follows.dispose();
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearchChanged(String text) {
    _debounce?.cancel();
    final q = text.trim();
    if (q.length < 2) {
      setState(() {
        _query = q;
        _hits = const [];
        _hunting = false;
      });
      return;
    }
    // A breath between keystrokes, so the network sees words, not letters.
    _debounce = Timer(const Duration(milliseconds: 350), () => _runSearch(q));
  }

  void _clearSearch() {
    _search.clear();
    _onSearchChanged('');
  }

  Future<void> _runSearch(String q) async {
    final stamp = ++_searchStamp;
    setState(() {
      _query = q;
      _hunting = true;
    });
    try {
      final hits = await widget.storefront.searchProducts(
        q,
        lat: _here?.latitude,
        lng: _here?.longitude,
      );
      if (!mounted || stamp != _searchStamp) return;
      setState(() {
        _hits = hits;
        _hunting = false;
      });
    } catch (_) {
      if (!mounted || stamp != _searchStamp) return;
      setState(() {
        _hits = const [];
        _hunting = false;
      });
    }
  }

  /// The street in the server's own order, before the paid shops are lifted
  /// to the top: kept so the spots alone can be asked again (144's quiet
  /// position) and the list re-arranged without asking for it again.
  List<DirectoryEntry> _server = const [];

  /// Which answer is the latest. A list asked by name and one asked from
  /// « près de moi » can cross on a slow line; the older must never land
  /// over the newer. The spots have their own, since they are also asked
  /// alone.
  int _listStamp = 0;
  int _spotStamp = 0;

  /// The strip's articles already counted as seen on this visit (071): a
  /// spot asked again from the phone's position is the same look, not a
  /// second one, and a spot is paid by what it is seen.
  final Set<String> _counted = {};

  void _countSeen() {
    // A hidden vitrine's spot is not seen, so it is not counted (150).
    final fresh = [for (final f in _shownFeatured) if (_counted.add(f.id)) f.id];
    if (fresh.isNotEmpty) unawaited(widget.storefront.recordSeen(fresh));
  }

  /// A paid shop leads the list, the rest keep the server's order (nearest
  /// first, or by name); the vitrines d'exemple close it.
  static List<DirectoryEntry> _arrange(List<DirectoryEntry> entries,
      Set<String> spotlights, Set<String> showcases) {
    bool real(DirectoryEntry e) => !showcases.contains(e.slug);
    return [
      ...entries.where((e) => real(e) && spotlights.contains(e.slug)),
      ...entries.where((e) => real(e) && !spotlights.contains(e.slug)),
      // In the server's order: the most photographed first (095).
      for (final slug in showcases) ...entries.where((e) => e.slug == slug),
    ];
  }

  Future<void> _load() async {
    final listStamp = ++_listStamp;
    final spotStamp = ++_spotStamp;
    setState(() {
      // The skeleton only for an empty page: a street already on screen
      // stays there while it is asked again (« près de moi »), rather than
      // blinking away and losing the place it was scrolled to.
      _loading = _entries.isEmpty;
      _error = null;
    });
    if (!widget.storefront.isConfigured) {
      setState(() {
        _error = context.tr('L\'annuaire a besoin d\'une connexion.');
        _loading = false;
      });
      return;
    }
    // What this phone hid (150), as read at the app's start (main.dart):
    // known at once, never a wait on the device to draw. Read before that
    // read lands, the street hears it when it does ([HiddenVitrines.changes]).
    _hidden = _hiddenStore.known ?? const {};
    // The street as this phone last saw it, at once (street_cache.dart):
    // on a slow line the shops show while the fresh list comes.
    final kept = _entries.isEmpty ? await widget.storefront.keptStreet() : null;
    if (kept != null && mounted && _entries.isEmpty && listStamp == _listStamp) {
      setState(() {
        _server = kept.entries;
        _entries = kept.entries;
        _previews = kept.previews;
        _loading = false;
      });
    }
    try {
      final here = _here;
      final spot = _here ?? _quiet;
      // The paid spots are a strip, not the page: if they fail to load the
      // shops still show, and the strip is simply absent.
      final results = await Future.wait([
        widget.storefront.directory(lat: here?.latitude, lng: here?.longitude),
        // Since 144 a spot shows only around its business: asked from
        // here when « près de moi » said where that is, or the phone
        // already allowed it (else the server takes the shopper's saved
        // pin, or shows none).
        widget.storefront
            .featured(lat: spot?.latitude, lng: spot?.longitude)
            .catchError((_) => const <FeaturedItem>[]),
        widget.storefront.spotlights(lat: spot?.latitude, lng: spot?.longitude),
        widget.storefront.showcaseSlugs(),
      ]);
      // A newer question was asked meanwhile: its answer is the one shown.
      if (!mounted || listStamp != _listStamp) return;
      final entries = results[0] as List<DirectoryEntry>;
      final showcases = results[3] as Set<String>;
      // The spots asked alone since (the phone's position): theirs stand.
      final spotsCurrent = spotStamp == _spotStamp;
      final spotlights =
          spotsCurrent ? results[2] as Set<String> : _spotlights;
      setState(() {
        _server = entries;
        _entries = _arrange(entries, spotlights, showcases);
        _spotlights = spotlights;
        _showcases = showcases;
        if (spotsCurrent) _featured = results[1] as List<FeaturedItem>;
        _loading = false;
      });
      // No network: the last look, said as such.
      if (widget.storefront.keptAt != null) _sayKept();
      // The strip is what a spot buys: count it as seen, in one call.
      _countSeen();
      unawaited(_loadPreviews());
    } catch (_) {
      if (!mounted || listStamp != _listStamp) return;
      if (_entries.isNotEmpty) {
        // The last look is on screen: it stays, said as such.
        _sayKept();
        return;
      }
      setState(() {
        _error = context.tr('L\'annuaire n\'a pas pu être chargé. Vérifiez le réseau.');
        _loading = false;
      });
    }
  }

  void _sayKept() {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(context.tr('Pas de réseau — les vitrines de votre dernière visite')),
      ));
  }

  Future<void> _loadPreviews() async {
    final stamp = _listStamp;
    try {
      final previews = await widget.storefront
          .previews([for (final e in _entries) e.slug]);
      if (mounted && stamp == _listStamp) setState(() => _previews = previews);
    } catch (_) {
      // The cards keep their names; the goods simply do not show.
    }
  }

  /// The phone's position when location is already allowed — never a
  /// prompt — then the spots asked again from there. Any failure leaves
  /// the street as it is.
  Future<void> _quietPosition() async {
    try {
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        return;
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.low,
          timeLimit: Duration(seconds: 10),
        ),
      );
      if (!mounted || _here != null) return;
      _quiet = LatLng(position.latitude, position.longitude);
      // Only the spots depend on it (144): the list keeps its order until
      // « près de moi », so it is not asked for again — nor its previews.
      await _loadSpots();
    } catch (_) {
      // No position: the server's saved pin, or no spot.
    }
  }

  /// The paid spots alone, asked again from [_quiet]: the strip and the
  /// sponsored shops at the top, the rest of the street as it is.
  Future<void> _loadSpots() async {
    if (!widget.storefront.isConfigured) return;
    final stamp = ++_spotStamp;
    final spot = _here ?? _quiet;
    try {
      final results = await Future.wait<Object>([
        widget.storefront
            .featured(lat: spot?.latitude, lng: spot?.longitude)
            .catchError((_) => const <FeaturedItem>[]),
        widget.storefront.spotlights(lat: spot?.latitude, lng: spot?.longitude),
      ]);
      if (!mounted || stamp != _spotStamp) return;
      final spotlights = results[1] as Set<String>;
      setState(() {
        _featured = results[0] as List<FeaturedItem>;
        _spotlights = spotlights;
        // Before the list has come, it is arranged when it does.
        if (_server.isNotEmpty) {
          _entries = _arrange(_server, spotlights, _showcases);
        }
      });
      _countSeen();
    } catch (_) {
      // The strip stays as it was.
    }
  }

  /// Ask the phone where it is, once, then reload nearest first. Every way
  /// this can fail — refused, switched off, no fix — is said in words; the
  /// tiles are still there in name order, so nothing is lost by refusing.
  Future<void> _nearMe() async {
    setState(() => _locating = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (!mounted) return;
        messenger.showSnackBar(SnackBar(
          content: Text(context.tr('Sans votre position, l\'annuaire reste par nom.')),
        ));
        return;
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      if (!mounted) return;
      _here = LatLng(position.latitude, position.longitude);
      await _load();
    } catch (_) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(
        content: Text(context.tr('Position introuvable. Vérifiez que le GPS est activé.')),
      ));
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _open(DirectoryEntry entry) =>
      context.go(Routes.storefront(entry.slug));

  Future<void> _directions(double lat, double lng) async {
    final uri = Uri.tryParse(directionsUrl(lat, lng));
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// A pin was tapped: the shop's name, where it is, how far, and the two
  /// things to do about it — look in the window, or go there.
  /// The map, full screen (package 3): the list stays the page, the map is
  /// a place you go and come back from.
  Future<void> _openMap() async {
    // The map (flutter_map and its tiles' machinery) is its own download,
    // fetched the first time somebody opens it: most visits never do, and
    // the street's first load on a slow line no longer carries it.
    try {
      await street_map.loadLibrary();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(context.tr('La carte n\'a pas pu s\'ouvrir. Vérifiez le réseau.')),
      ));
      return;
    }
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => street_map.DirectoryMapPage(
        entries: _shownEntries,
        previews: _previews,
        here: _here,
        fallback: _ouaga,
        onOpen: (e) {
          Navigator.of(context).pop();
          _open(e);
        },
        onDirections: (e) => _directions(e.lat!, e.lng!),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return ShopPage(
      title: context.tr('Marakaj — les vitrines'),
      brand: const MaraWordmark(key: Key('mara-header'), height: 34),
      announcements: ShopPage.street,
      trailing: _AccountCorner(session: widget.session),
      body: widget.tickets == null && widget.invitations == null ? _body(context) : Column(children: [
        if (widget.tickets != null) StreetTicketsBar(store: widget.tickets!),
        // the cards confirmed (183), as the tickets
        if (widget.invitations != null) StreetInvitationsBar(repo: widget.invitations!),
        Expanded(child: _body(context)),
      ]),
    );
  }

  Widget _body(BuildContext context) {
    return _loading
          ? const ShopSkeleton.street()
          : _error != null
              ? ShopNotice(
                  text: _error!,
                  action: OutlinedButton(
                      onPressed: _load, child: Text(context.tr('Réessayer'))),
                )
              : _Street(
                  // The public events (162), in their own strip.
                  events: StreetEventsStrip(storefront: widget.storefront, capture: widget.capture),
                  // « Créer mon activité » (134), at the top of the list,
                  // for anybody with no business, signed in or not —
                  // until closed on this device, or a business is theirs.
                  invite: ListenableBuilder(
                    listenable: widget.session,
                    builder: (context, _) {
                      final phase = widget.session.phase;
                      final noBusiness = phase == SessionPhase.signedOut ||
                          phase == SessionPhase.noOrg;
                      if (_inviteClosed || !noBusiness) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.only(top: 24),
                        child: StreetInviteCard(
                            onCreate: _create, onClose: _closeInvite),
                      );
                    },
                  ),
                  entries: _shownEntries,
                  previews: _previews,
                  featured: _shownFeatured,
                  spotlights: _spotlights.difference(_hidden),
                  hiddenCount: _hidden.length,
                  onHidden: _openHidden,
                  showcases: _showcases,
                  follows: _follows,
                  capture: widget.capture,
                  here: _here,
                  fallback: _ouaga,
                  locating: _locating,
                  onNearMe: _nearMe,
                  onToggleMap: _openMap,
                  onOpen: _open,
                  search: _search,
                  query: _query,
                  hits: _shownHits,
                  hunting: _hunting,
                  onSearchChanged: _onSearchChanged,
                  onClearSearch: _clearSearch,
                );
  }
}

/// The account corner of the header: what it offers depends on who is here.
///
/// A stranger gets "Se connecter". Somebody locked out gets the way back in.
/// A shopper with no business gets their profile, the way to become a seller
/// (or to join a business with a code), and the way out. A member of a
/// business gets their businesses, their profile, and the way out.
class _AccountCorner extends StatelessWidget {
  const _AccountCorner({required this.session});

  final SessionController session;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        switch (session.phase) {
          case SessionPhase.booting:
          case SessionPhase.resolving:
            return const SizedBox.shrink();
          case SessionPhase.signedOut:
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton(
                onPressed: () => context.go(Routes.signIn),
                child: Text(context.tr('Se connecter')),
              ),
            );
          case SessionPhase.locked:
          case SessionPhase.choosingPin:
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton(
                onPressed: () => context.go(Routes.pin),
                child: Text(context.tr('Ouvrir')),
              ),
            );
          case SessionPhase.twoStep:
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton(
                onPressed: () => context.go(Routes.twoStep),
                child: Text(context.tr('Ouvrir')),
              ),
            );
          case SessionPhase.noOrg:
          case SessionPhase.picking:
          case SessionPhase.ready:
            // The three doors the owner asked for, in a row: the boutique,
            // the livraison, the person. A member's boutique button opens
            // their business (or the picker when several and none is
            // remembered); a shopper's opens the way to have one.
            final member = session.phase != SessionPhase.noOrg;
            final open = session.lastOrgId;
            // Said in the business's own word (120): a farmer's door is
            // « Ma ferme », not « Ma boutique » — the remembered business's
            // kind, or the one kind of all of them; several kinds and none
            // remembered: « Mes activités ».
            final home = session.orgById(open);
            final kinds = {
              for (final o in [if (home != null) home else ...session.orgs])
                o.isAssociation ? 'association' : o.isEvents ? 'events' : o.profile == 'farm' ? 'farm' : 'retail',
            };
            final business = kinds.length > 1
                ? context.tr('Mes activités')
                : switch (kinds.firstOrNull) {
                    'farm' => context.tr('Ma ferme'),
                    'association' => context.tr('Mon association'),
                    'events' => context.tr('Mon événementiel'),
                    _ => context.tr('Ma boutique'),
                  };
            final narrow = MediaQuery.sizeOf(context).width < 360;
            const compact = VisualDensity(horizontal: -2, vertical: -2);
            final padding = EdgeInsets.symmetric(horizontal: narrow ? 10 : 14);
            // A large text size on a small phone (320 px at 1.3): the
            // worded button stays one line beside the wordmark, the
            // wordmark readable (134's review).
            return MediaQuery.withClampedTextScaling(
              maxScaleFactor: narrow ? 1.1 : 1.3,
              child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // « Admin » (104): the command center, for a platform admin.
                const AdminPill(),
                // A word, never a bare picture (134, mockup 1): the owner's
                // testers did not find the little shop with a plus. A
                // member's opens their business; everybody else's opens
                // the creation form itself — not the join-or-create page,
                // which stays for people invited to a business.
                if (member)
                  Tooltip(
                    message: business,
                    child: FilledButton.tonalIcon(
                    key: const Key('street-my-business'),
                    style: FilledButton.styleFrom(
                        visualDensity: compact, padding: padding),
                    // `replace`, not `go`: entering the business world takes
                    // the street's place in history, so back from the picker,
                    // the console or a store never falls out onto the public
                    // page — the owner found that jarring, and it was.
                    onPressed: () => context
                        .replace(open != null ? Routes.org(open) : Routes.picker),
                    icon: const Icon(Icons.store_outlined, size: 18),
                    label: Text(business),
                  ))
                else
                  FilledButton.icon(
                    key: const Key('street-sell'),
                    style: FilledButton.styleFrom(
                      visualDensity: compact,
                      padding: padding,
                      backgroundColor: ShopStyle.ink,
                      foregroundColor: ShopStyle.paper,
                    ),
                    onPressed: () => context.push(Routes.createBusiness),
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(context.tr('Vendre sur Marakaj')),
                  ),
                // The shopper's bell (115): their orders and vitrines.
                const ShopperBell(),
                PopupMenuButton<String>(
                  key: const Key('street-account'),
                  tooltip: context.tr('Mon compte'),
                  icon: const Icon(Icons.person_outline),
                  onSelected: (choice) async {
                    switch (choice) {
                      case 'orders':
                        context.go(Routes.myOrders);
                      // A shopper's own page (113); a business's people
                      // keep their Compte, and their names here.
                      case 'profile':
                        context.go(member ? Routes.myProfile : Routes.shopperProfile);
                      case 'create':
                        context.push(Routes.createBusiness);
                      case 'join':
                        context.push(Routes.join);
                      // The helmet left the header for here (134): fewer
                      // pictures at the top.
                      case 'courier':
                        context.go(Routes.courier);
                      case 'out':
                        await session.signOut();
                    }
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: 'orders',
                      child: ListTile(
                        leading: const Icon(Icons.receipt_long_outlined),
                        title: Text(context.tr('Mes commandes')),
                      ),
                    ),
                    PopupMenuItem(
                      value: 'profile',
                      child: ListTile(
                        leading: const Icon(Icons.person_outline),
                        title: Text(context.tr('Mon profil')),
                      ),
                    ),
                    const PopupMenuDivider(),
                    // For somebody with no business (134): the same door as
                    // the header's, where people look for it.
                    if (!member) ...[
                      PopupMenuItem(
                        key: const Key('menu-create-business'),
                        value: 'create',
                        child: ListTile(
                          leading: const Icon(Icons.add_business_outlined),
                          title: Text(context.tr('Créer mon activité')),
                        ),
                      ),
                      PopupMenuItem(
                        key: const Key('menu-join'),
                        value: 'join',
                        child: ListTile(
                          leading: const Icon(Icons.vpn_key_outlined),
                          title: Text(context.tr('J\'ai un code d\'invitation')),
                        ),
                      ),
                    ],
                    PopupMenuItem(
                      key: const Key('menu-courier'),
                      value: 'courier',
                      child: ListTile(
                        leading: const Icon(Icons.sports_motorsports_outlined),
                        title: Text(context.tr('Espace livreur')),
                      ),
                    ),
                    const PopupMenuDivider(),
                    PopupMenuItem(
                      value: 'out',
                      child: ListTile(
                        leading: const Icon(Icons.logout),
                        title: Text(context.tr('Se déconnecter')),
                      ),
                    ),
                  ],
                ),
              ],
            ));
        }
      },
    );
  }
}

class _Street extends StatelessWidget {
  const _Street({
    this.invite,
    this.events,
    required this.entries,
    required this.previews,
    required this.featured,
    this.spotlights = const {},
    this.showcases = const {},
    this.follows,
    required this.capture,
    required this.here,
    required this.fallback,
    required this.locating,
    required this.onNearMe,
    required this.onToggleMap,
    required this.onOpen,
    required this.search,
    required this.query,
    required this.hits,
    required this.hunting,
    required this.onSearchChanged,
    required this.onClearSearch,
    this.hiddenCount = 0,
    this.onHidden,
  });

  /// How many vitrines this device hid (150), and the way to their list —
  /// at the street's foot, where somebody with no account finds it.
  final int hiddenCount;
  final VoidCallback? onHidden;

  /// « Créer mon activité » (134), first in the list; null or empty for
  /// whoever has a business.
  final Widget? invite;

  /// « Événements » (162): the public events, before the paid spots.
  final Widget? events;
  final List<DirectoryEntry> entries;
  final Map<String, List<ShopPreview>> previews;
  final List<FeaturedItem> featured;
  final Set<String> spotlights;
  final Set<String> showcases;

  /// The ♥ on each card (113), once the shopper's follows are known.
  final Follows? follows;
  final CaptureRepository capture;
  final LatLng? here;
  final LatLng fallback;
  final bool locating;
  final VoidCallback onNearMe;
  final VoidCallback onToggleMap;
  final void Function(DirectoryEntry) onOpen;

  final TextEditingController search;
  final String query;
  final List<ProductHit> hits;
  final bool hunting;
  final void Function(String) onSearchChanged;
  final VoidCallback onClearSearch;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 560;
    final columns = ShopStyle.columnsFor(width);
    final located = here != null;

    return ShopScroll(
      // « Devenir livreur » at the street's foot (112), and the footer on
      // the page's bottom edge however few the shops (122).
      footer: ShopWidth(
          child: ShopFooter(
              onBecomeCourier: () => context.go(Routes.becomeCourier),
              hiddenCount: hiddenCount,
              onHidden: onHidden)),
      children: [
        // The hero settles in as the page opens.
        Reveal(
          child: ColoredBox(
          color: ShopStyle.stone,
          child: ShopWidth(
            // Compact (package 3): the audit measured this band at 480 px
            // on a phone — with the map open, the shops started below the
            // fold. One line of title, one of explanation, then the tools.
            padding: EdgeInsets.symmetric(
                horizontal: 20, vertical: wide ? 36 : 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // A greeting by the phone's hour (the owner), then what
                // the street is.
                Text(
                  streetGreeting(context, DateTime.now()),
                  key: const Key('street-slogan'),
                  style: TextStyle(
                    fontSize: wide ? 32 : 24,
                    height: 1.15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    color: ShopStyle.ink,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  context.tr('Les boutiques près de vous : articles, prix et numéro, tenus par chaque boutique.'),
                  style: const TextStyle(fontSize: 14, color: ShopStyle.mist),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: locating ? null : onNearMe,
                      icon: locating
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: ShopStyle.paper),
                            )
                          : Icon(located ? Icons.near_me : Icons.my_location,
                              size: 18),
                      label: Text(located ? context.tr('Actualiser') : context.tr('Près de moi')),
                    ),
                    OutlinedButton.icon(
                      onPressed: entries.isEmpty ? null : onToggleMap,
                      icon: const Icon(Icons.map_outlined, size: 18),
                      label: Text(context.tr('Voir la carte')),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                // The search across every window: an article by its name,
                // wherever it is on the street.
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: TextField(
                    controller: search,
                    onChanged: onSearchChanged,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: context.tr('Chercher un article — savon, riz, café…'),
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: search.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: context.tr('Effacer'),
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: onClearSearch,
                            ),
                      filled: true,
                      fillColor: ShopStyle.paper,
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: const BorderSide(color: ShopStyle.line),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: const BorderSide(color: ShopStyle.line),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: const BorderSide(
                            color: ShopStyle.ink, width: 1.4),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        ),
        // While a search is live the results are the page; the strip, the
        // map and the list wait behind the cross that clears it.
        if (query.length >= 2)
          ShopWidth(
            child: _SearchResults(
              query: query,
              hits: hits,
              hunting: hunting,
              located: here != null,
              capture: capture,
            ),
          )
        else
        ShopWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ?invite,
              ?events,
              // The paid spots, when there are any: a strip, not the page.
              if (featured.isNotEmpty) ...[
                const SizedBox(height: 32),
                ShopSectionLabel(context.tr('À la une'), note: context.tr('Sponsorisé')),
                const SizedBox(height: 14),
                // As tall as a tile at the reader's text size (UI audit
                // SH-1: a fixed 244 cut the shop's name at 1.3): the 156 px
                // square, two lines of name, the price, the shop.
                SizedBox(
                  height: 156 + 8 + 2 + 8 +
                      MediaQuery.textScalerOf(context).scale(14 * 1.25 * 2 + 13 * 1.4 + 12 * 1.4),
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: featured.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (context, i) => ScrollReveal(
                      delay: KajMotion.stagger(i),
                      child: Lift(
                        // The photograph leans in (ZoomOnHover); the tile holds still.
                        scale: 1.0,
                        child: _FeaturedTile(
                          item: featured[i],
                          capture: capture,
                          onTap: () => context
                              .go(Routes.storefront(featured[i].shopSlug)),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 32),
              ShopSectionLabel(
                located ? context.tr('Les plus proches') : context.tr('Toutes les vitrines'),
                note: entries.isEmpty
                    ? null
                    : '${entries.length} vitrine${entries.length > 1 ? 's' : ''}',
              ),
              const SizedBox(height: 18),
              if (entries.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text(context.tr('Aucune vitrine ouverte pour le moment.'),
                      style: const TextStyle(fontSize: 15, color: ShopStyle.mist)),
                )
              else
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: wide ? 24 : 14,
                    mainAxisSpacing: wide ? 36 : 26,
                    childAspectRatio: 0.82,
                  ),
                  itemCount: entries.length,
                  itemBuilder: (context, i) => ScrollReveal(
                    delay: KajMotion.stagger(i),
                    child: Lift(
                      // The photograph leans in (ZoomOnHover); the tile holds still.
                      scale: 1.0,
                      child: _ShopTile(
                        entry: entries[i],
                        located: located,
                        previews: previews[entries[i].slug] ?? const [],
                        sponsored: spotlights.contains(entries[i].slug),
                        far: showcases.contains(entries[i].slug),
                        follows: follows,
                        capture: capture,
                        onOpen: () => onOpen(entries[i]),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// What the search found: articles from every window, each naming its shop.
/// Empty is said in words, with the query echoed so the shopper sees what
/// the street actually heard.
class _SearchResults extends StatelessWidget {
  const _SearchResults({
    required this.query,
    required this.hits,
    required this.hunting,
    required this.located,
    required this.capture,
  });

  final String query;
  final List<ProductHit> hits;
  final bool hunting;
  final bool located;
  final CaptureRepository capture;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 560;
    final columns = ShopStyle.columnsFor(width);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 32),
        ShopSectionLabel(
          context.tr('Résultats'),
          note: hunting
              ? null
              : (hits.length > 1
                  ? context.tr('{n} articles', {'n': hits.length})
                  : context.tr('{n} article', {'n': hits.length})),
        ),
        const SizedBox(height: 18),
        if (hunting)
          ShopSkeleton.grid(tiles: 3)
        else if (hits.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              context.tr('Aucun article ne répond à « {query} ». Essayez un autre mot.', {'query': query}),
              style: const TextStyle(fontSize: 15, color: ShopStyle.mist),
            ),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: wide ? 24 : 14,
              mainAxisSpacing: wide ? 36 : 26,
              childAspectRatio: wide ? 0.66 : 0.58,
            ),
            itemCount: hits.length,
            itemBuilder: (context, i) => ScrollReveal(
              delay: KajMotion.stagger(i),
              child: Lift(
                // The photograph leans in (ZoomOnHover); the tile holds still.
                scale: 1.0,
                child: _HitTile(
                  hit: hits[i],
                  located: located,
                  capture: capture,
                  onTap: () =>
                      context.go(Routes.storefront(hits[i].shopSlug)),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// One found article: the photograph, the name, the price, and — because the
/// answer spans the whole street — the shop it is in and how far that is.
class _HitTile extends StatelessWidget {
  const _HitTile({
    required this.hit,
    required this.located,
    required this.capture,
    required this.onTap,
  });

  final ProductHit hit;
  final bool located;
  final CaptureRepository capture;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final money = moneyFormat(hit.currency);
    final distance = distanceLabel(hit.distanceKm, language: context.trLanguage);
    final shopLine = distance == null ? hit.shopName : context.tr('{shopName} · {distance}', {'shopName': hit.shopName, 'distance': distance});
    // One button to a screen reader, read in the order a sighted shopper
    // reads it: the article, its price, whether there is any, the shop.
    return Semantics(
      button: true,
      label: [
        hit.name,
        money.format(hit.price),
        if (!hit.inStock) context.tr('épuisé'),
        context.tr('chez {shop}', {'shop': hit.shopName}),
        if (distance != null) context.tr('à {distance}', {'distance': distance}),
      ].join(', '),
      hint: context.tr('Ouvrir la vitrine'),
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1.15,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: ColoredBox(
                  color: ShopStyle.stone,
                  child: Opacity(
                    opacity: hit.inStock ? 1 : 0.45,
                    child: _Photo(photoKey: hit.photoKey, capture: capture),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(hit.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    height: 1.25,
                    color: ShopStyle.ink)),
            const SizedBox(height: 2),
            Text(
              hit.inStock
                  ? money.format(hit.price)
                  : '${money.format(hit.price)} · ${context.tr('Épuisé')}',
              style: const TextStyle(fontSize: 13, color: ShopStyle.mist),
            ),
            Text(shopLine,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ShopStyle.mist)),
          ],
        ),
      ),
    );
  }
}

/// One paid spot: the photograph on its square, the name, the price, and
/// the shop it comes from — because the spot sells the shop, not the app.
class _FeaturedTile extends StatelessWidget {
  const _FeaturedTile({
    required this.item,
    required this.capture,
    required this.onTap,
  });

  final FeaturedItem item;
  final CaptureRepository capture;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final money = moneyFormat(item.currency);
    return SizedBox(
      width: 156,
      child: Semantics(
        button: true,
        label: [
          item.name,
          money.format(item.price),
          if (!item.inStock) context.tr('épuisé'),
          context.tr('chez {shop}', {'shop': item.shopName}),
          context.tr('à la une'),
        ].join(', '),
        hint: context.tr('Ouvrir la vitrine'),
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: 1,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: ColoredBox(
                    color: ShopStyle.stone,
                    child: Opacity(
                      opacity: item.inStock ? 1 : 0.45,
                      child: _Photo(photoKey: item.photoKey, capture: capture),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(item.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                      color: ShopStyle.ink)),
              const SizedBox(height: 2),
              Text(money.format(item.price),
                  style: const TextStyle(fontSize: 13, color: ShopStyle.mist)),
              Text(item.shopName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: ShopStyle.mist)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A photo, fetched once through the public read and held for the life of
/// the tile — a rebuild must not refetch a picture on a slow link.
class _Photo extends StatefulWidget {
  const _Photo({required this.photoKey, required this.capture});

  final String? photoKey;
  final CaptureRepository capture;

  @override
  State<_Photo> createState() => _PhotoState();
}

class _PhotoState extends State<_Photo> {
  @override
  Widget build(BuildContext context) {
    const placeholder = Center(
      child: Icon(Icons.image_outlined, size: 30, color: ShopStyle.line),
    );
    final key = widget.photoKey;
    if (key == null) return placeholder;
    // Asked for once near the screen, at the size it is drawn (lazy_photo).
    return LazyPhoto(
      id: key,
      load: (width) => widget.capture.publicObjectBytes(key, width: width),
      placeholder: placeholder,
      builder: (context, bytes, width) => ClipRect(
        // The picture leans in under the pointer; its frame holds still.
        child: ZoomOnHover(
          child: Image.memory(bytes,
              fit: BoxFit.cover,
              cacheWidth: width,
              semanticLabel: context.tr('Photo de l\'article')),
        ),
      ),
    );
  }
}

/// One shop: a square showing what it sells (_ShopFace), the name, one line
/// about it, and — once the shopper said where they are — how far.
class _ShopTile extends StatelessWidget {
  const _ShopTile({
    required this.entry,
    required this.located,
    required this.onOpen,
    required this.capture,
    this.previews = const [],
    this.sponsored = false,
    this.far = false,
    this.follows,
  });

  final DirectoryEntry entry;

  /// The ♥ (113), at the foot of the square, when the follows are known.
  final Follows? follows;

  /// A vitrine d'exemple (094): « Pas à proximité » on the square.
  final bool far;

  /// Paid for the top of the list (071), and said so on the card.
  final bool sponsored;
  final bool located;
  final VoidCallback onOpen;
  final CaptureRepository capture;

  /// Up to three of the shop's articles (070), photographed first.
  final List<ShopPreview> previews;

  @override
  Widget build(BuildContext context) {
    final line = (entry.address ?? '').trim().isNotEmpty
        ? entry.address!.trim()
        : (entry.blurb ?? '').trim();
    final distance = distanceLabel(entry.distanceKm, language: context.trLanguage);
    final second = line.isNotEmpty
        ? line
        : (located && !entry.hasLocation
            ? context.tr('Position non renseignée')
            : context.tr(_labelFor(entry.profile)));

    final follows = this.follows;
    final tile = Semantics(
      button: true,
      label: [
        entry.name,
        if (line.isNotEmpty) context.tr(_labelFor(entry.profile)),
        second,
        if (distance != null) context.tr('à {distance}', {'distance': distance}),
        if (sponsored) context.tr('sponsorisé'),
        if (far) context.tr('pas à proximité'),
        // What the square shows a sighted shopper (070), said too.
        if (previews.isNotEmpty)
          context.tr('vend {names}', {'names': previews.map((p) => p.name).join(', ')}),
      ].join(', '),
      hint: context.tr('Ouvrir la vitrine'),
      onTap: onOpen,
      excludeSemantics: true,
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Flexible (144): at 320 px with text × 1.3 the name and the
            // line under it outgrew the grid's cell by 14 px; the square
            // gives way rather than the words.
            Flexible(
              child: AspectRatio(
              aspectRatio: 1.15,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: ColoredBox(
                  color: ShopStyle.stone,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // What the shop sells, not its initial (070): its
                      // photographs when it has some, else its articles
                      // and prices like a menu board.
                      _ShopFace(
                          previews: previews,
                          capture: capture,
                          profileIcon: _iconFor(entry.profile)),
                      if (sponsored)
                        const Positioned(
                          left: 10,
                          top: 10,
                          child: SponsoredTag(),
                        )
                      else if (far)
                        const Positioned(
                          left: 10,
                          top: 10,
                          child: FarBadge(key: Key('tile-far')),
                        ),
                      // An association on the street (098) says so on its
                      // card: services to book, not a shop.
                      if (entry.profile == 'association' ||
                          entry.profile == 'church')
                        Positioned(
                          left: 10,
                          bottom: 10,
                          child: Container(
                            key: const Key('tile-association'),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: maraDeep,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(context.tr('Association'),
                                style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: maraCaramel)),
                          ),
                        ),
                      if (distance != null)
                        Positioned(
                          right: 10,
                          top: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: ShopStyle.ink,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(distance,
                                style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: ShopStyle.paper)),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            ),
            const SizedBox(height: 10),
            Text(
              entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                  color: ShopStyle.ink),
            ),
            const SizedBox(height: 3),
            Text(
              second,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: ShopStyle.mist),
            ),
          ],
        ),
      ),
    );
    if (follows == null) return tile;
    // The ♥ over the square's foot, beside the tile rather than in it: its
    // own button for a screen reader, its own tap.
    return LayoutBuilder(
      builder: (context, box) => Stack(
        children: [
          tile,
          Positioned(
            right: 8,
            top: box.maxWidth / 1.15 - 44,
            child: FollowHeart(follows: follows, slug: entry.slug, onCard: true),
          ),
        ],
      ),
    );
  }

  static IconData _iconFor(String profile) => switch (profile) {
        'farm' => Icons.agriculture_outlined,
        'association' || 'church' => Icons.groups_outlined,
        _ => Icons.storefront_outlined,
      };

  static String _labelFor(String profile) => switch (profile) {
        'farm' => 'Ferme',
        'association' || 'church' => 'Association',
        _ => 'Boutique',
      };
}


/// A directory card's square (070). Photographs: the first large, two
/// small beside it. No photographs: the articles and their prices, set
/// like a menu board. Nothing at all: the kind of place, quietly.
class _ShopFace extends StatelessWidget {
  const _ShopFace({
    required this.previews,
    required this.capture,
    required this.profileIcon,
  });

  final List<ShopPreview> previews;
  final CaptureRepository capture;
  final IconData profileIcon;

  @override
  Widget build(BuildContext context) {
    final photos = previews.where((p) => p.photoKey != null).toList();
    if (photos.isNotEmpty) {
      final rest = previews.where((p) => p != photos.first).take(2).toList();
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 2,
            child: _Photo(photoKey: photos.first.photoKey, capture: capture),
          ),
          if (rest.isNotEmpty) ...[
            const SizedBox(width: 2),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < rest.length; i++) ...[
                    if (i > 0) const SizedBox(height: 2),
                    Expanded(
                      child: rest[i].photoKey != null
                          ? _Photo(photoKey: rest[i].photoKey, capture: capture)
                          : _MiniLabel(name: rest[i].name),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    }
    if (previews.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            for (final p in previews)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(p.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: ShopStyle.ink)),
                    ),
                    const SizedBox(width: 8),
                    // The shop's own money (144): « 12,50 EUR » for a Paris
                    // shop, « 1 500 FCFA » here — whole, shrunk rather than
                    // cut on a narrow card. Before 140 is installed the
                    // money is not said: the franc CFA, as the card always
                    // assumed.
                    Flexible(
                      child: MoneyText(
                        moneyFormat(p.currency ?? 'XOF').format(p.price),
                        textKey: Key('street-preview-price-${p.productId}'),
                        alignment: Alignment.centerRight,
                        style: const TextStyle(fontSize: 13, color: ShopStyle.mist),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    }
    return Center(child: Icon(profileIcon, size: 34, color: ShopStyle.line));
  }
}

class _MiniLabel extends StatelessWidget {
  const _MiniLabel({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: ShopStyle.line,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Align(
          alignment: Alignment.bottomLeft,
          // One line, shrunk to fit rather than broken mid-word.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.bottomLeft,
            child: Text(name,
                maxLines: 1,
                style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: ShopStyle.ink)),
          ),
        ),
      ),
    );
  }
}


/// "Sponsorisé" on a paid place (071): a spot is bought, and the street
/// says which ones are.
class SponsoredTag extends StatelessWidget {
  const SponsoredTag({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: ShopStyle.paper.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(context.tr('Sponsorisé'),
          style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
              color: ShopStyle.ink)),
    );
  }
}

/// « Vous vendez, élevez ou gérez une association ? » (134, mockup 1): the
/// card at the top of the market's list for anybody with no business,
/// signed in or not. Its button goes straight to the creation form; its ×
/// closes it on this device.
class StreetInviteCard extends StatelessWidget {
  const StreetInviteCard({super.key, required this.onCreate, required this.onClose});

  final VoidCallback onCreate;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    Widget chip(IconData icon, String label) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: maraPaper.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(99),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: maraCaramel),
              const SizedBox(width: 6),
              Text(label,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600, color: maraPaper)),
            ],
          ),
        );
    return Container(
      key: const Key('street-invite'),
      padding: const EdgeInsets.fromLTRB(18, 14, 8, 18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [maraEspresso, maraBlack],
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    context.tr('GRATUIT · 3 MINUTES'),
                    style: const TextStyle(
                        fontSize: 12,
                        letterSpacing: 1.4,
                        fontWeight: FontWeight.w800,
                        color: maraCaramel),
                  ),
                ),
              ),
              IconButton(
                key: const Key('street-invite-close'),
                tooltip: context.tr('Fermer'),
                onPressed: onClose,
                icon: const Icon(Icons.close, color: maraPaper, size: 20),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Text(
              // the Événementiel named too once it is offered (152, as the
              // creation's own screen: create_my_business_screen)
              eventsShownFor(context)
                  ? context.tr('Vous vendez, élevez, gérez une association ou organisez des événements ?')
                  : context.tr('Vous vendez, élevez ou gérez une association ?'),
              style: const TextStyle(
                  fontSize: 20,
                  height: 1.2,
                  fontWeight: FontWeight.w800,
                  color: maraPaper),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              chip(Icons.storefront_outlined, context.tr('Boutique')),
              chip(Icons.agriculture_outlined, context.tr('Ferme')),
              chip(Icons.volunteer_activism_outlined, context.tr('Association')),
              if (eventsShownFor(context)) chip(Icons.celebration_outlined, context.tr('Événementiel')),
            ],
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            // At least 52 high, taller with large text: a fixed 52 cut
            // « Créer mon activité » in half at the phone's big font.
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                  minWidth: double.infinity, minHeight: 52),
              child: FilledButton(
                key: const Key('street-invite-create'),
                onPressed: onCreate,
                style: FilledButton.styleFrom(
                  backgroundColor: maraCaramel,
                  foregroundColor: maraBlack,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(26)),
                ),
                child: Text(context.tr('Créer mon activité'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w800)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
