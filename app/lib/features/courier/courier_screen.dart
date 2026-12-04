import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:url_launcher/url_launcher.dart';

import '../../core/courier/courier_repository.dart';
import '../../core/errors.dart' show describeError;
import '../../core/format/money.dart';
import '../../core/nav/app_scope.dart';
import '../../core/notify/notifications_repository.dart';
import '../../core/orders/orders.dart';
import '../../core/nav/router.dart';
import '../../core/nav/url_tabs.dart';
import '../../core/storefront/storefront_repository.dart';
import '../storefront/shop_skeleton.dart';
import '../storefront/shop_style.dart';
import '../notify/notifications_screen.dart' show NotificationBell;
import '../notify/push_offer.dart';
import 'package:kaj_app/core/l10n/tr.dart';
import 'package:kaj_app/core/theme/mara_sheet.dart';
import '../../core/format/decimal.dart';

/// The livreur's whole world on one page.
///
/// The same address serves every stage of being a courier, because the
/// stages are the server's to say: never registered → the pitch and one
/// button; pending → "à l'étude"; suspended → said in words; approved →
/// two tabs, the board of ready deliveries and their own courses. A job
/// card carries the three things a courier acts on — where to collect
/// (with the itinerary), where to bring (with the itinerary), what to
/// collect at the door — and exactly one button per state.
class CourierScreen extends StatefulWidget {
  const CourierScreen({
    super.key,
    required this.courier,
    this.where = const CourierWhere(),
  });

  final CourierRepository courier;

  /// Where the phone is (122); a stand-in in tests.
  final CourierWhere where;

  @override
  State<CourierScreen> createState() => _CourierScreenState();
}

/// The phone's position for the board (122), through geolocator — on
/// Android and in a browser alike (getCurrentPosition).
class CourierWhere {
  const CourierWhere();

  Future<LocationPermission> check() => Geolocator.checkPermission();

  Future<LocationPermission> request() => Geolocator.requestPermission();

  Future<Position> current() => Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 12),
        ),
      );

  /// Not on the web: there it throws, and the caller takes null.
  Future<Position?> lastKnown() async {
    try {
      return await Geolocator.getLastKnownPosition()
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      return null;
    }
  }
}

class _CourierScreenState extends State<CourierScreen>
    with SingleTickerProviderStateMixin, UrlTabsMixin {
  @override
  List<String> get tabSlugs => const ['disponibles', 'courses'];

  String? _status;
  List<DeliveryJob> _board = const [];
  List<DeliveryJob> _mine = const [];
  List<CourierEarnings> _earnings = const [];

  /// Cash collected at doors, not yet handed to the shops (073).
  List<CashHeld> _cash = const [];

  /// What the courier carries against the cap (146), money by money.
  List<CashCap> _cap = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  /// The page re-checks itself (the #110 lesson, here for couriers): an
  /// applicant waiting on "à l'étude" is carried in when the platform says
  /// yes, and an approved courier's board fills without pulling to refresh.
  /// Approval rings the bell, but this page has no bell — so it asks.
  Timer? _poll;
  int _ticks = 0;
  static const _pollEvery = Duration(seconds: 20);

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(_pollEvery, (_) => _recheck());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  /// Every tick while waiting for approval; every third (a minute) on the
  /// board. Silent, and never while the courier is mid-action.
  Future<void> _recheck() async {
    if (!mounted || _busy || _loading || !widget.courier.isConfigured) return;
    _ticks++;
    if (_status == 'approved' && _ticks % 3 != 0) return;
    if (_status == 'suspended') return;
    await _load(silent: true);
  }

  Future<void> _load({bool silent = false}) async {
    // After an await (a course finished on the map pops this page): the
    // page may be gone (K-2).
    if (!mounted) return;
    setState(() {
      if (!silent) _loading = true;
      _error = null;
    });
    if (!widget.courier.isConfigured) {
      setState(() {
        _error = context.tr('L\'espace livreur a besoin d\'une connexion.');
        _loading = false;
      });
      return;
    }
    try {
      final status = await widget.courier.status();
      var board = const <DeliveryJob>[];
      var mine = const <DeliveryJob>[];
      var earnings = const <CourierEarnings>[];
      var cash = const <CashHeld>[];
      var cap = const <CashCap>[];
      if (status == 'approved') {
        final here = _here;
        final results = await Future.wait([
          // Nearest shop first from where the phone is (073, 122), once
          // known; the first load never waits for it.
          widget.courier.board(lat: here?.latitude, lng: here?.longitude),
          widget.courier.mine(),
          // The tally is a strip, not the page: if it fails, the board
          // still shows and the strip is simply absent.
          widget.courier
              .earnings()
              .catchError((_) => const <CourierEarnings>[]),
          widget.courier.cash().catchError((_) => const <CashHeld>[]),
          widget.courier.cashCap().catchError((_) => const <CashCap>[]),
        ]);
        board = results[0] as List<DeliveryJob>;
        mine = results[1] as List<DeliveryJob>;
        earnings = results[2] as List<CourierEarnings>;
        cash = results[3] as List<CashHeld>;
        cap = results[4] as List<CashCap>;
      }
      if (!mounted) return;
      setState(() {
        _status = status;
        _board = board;
        _mine = mine;
        _earnings = earnings;
        _cash = cash;
        _cap = cap;
        _loading = false;
      });
      if (status == 'approved' && _here == null && !_locating) {
        unawaited(_locate());
      }
    } catch (_) {
      if (!mounted) return;
      if (silent) return; // No signal is not news: what is on screen stays.
      setState(() {
        _error = context.tr('L\'espace livreur n\'a pas pu être chargé. Vérifiez le réseau.');
        _loading = false;
      });
    }
  }

  Position? _here;
  bool _locating = false;

  /// The city and the radius (122), for the line that asks for the
  /// position and for the empty board.
  CourierReach? _reach;

  /// Asked once per opening, so « Plus tard » is not asked again at the
  /// next refresh.
  bool _asked = false;

  /// The phone's position now (122): the board shows the street's
  /// deliveries but those known beyond the radius, nearest first, and
  /// keeps the position for the bell. Asks the permission with one line
  /// saying why; on refusal or failure the board stays as it is — the
  /// server falls back on the city, then shows everything.
  Future<void> _locate() async {
    _locating = true;
    _reach = await widget.courier.reach();
    if (mounted) setState(() {});
    final here = await _where();
    if (!mounted || here == null) return;
    _here = here;
    try {
      final board = await widget.courier
          .board(lat: here.latitude, lng: here.longitude);
      if (mounted) setState(() => _board = board);
    } catch (_) {}
  }

  /// The current position, after the permission prompt (Android, and
  /// browsers through getCurrentPosition); else the last known one; null
  /// when refused, unknown or without the plugin.
  Future<Position?> _where() async {
    final where = widget.where;
    try {
      var permission = await where.check();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.unableToDetermine) {
        if (_asked || !mounted) return null;
        _asked = true;
        final go = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            content: Text(context.tr('Pour voir les livraisons à moins de {km} km',
                {'km': '${_reach?.radiusKm ?? 10}'})),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialog).pop(false),
                child: Text(context.tr('Plus tard')),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialog).pop(true),
                child: Text(context.tr('Activer la position')),
              ),
            ],
          ),
        );
        if (go != true) return null;
        permission = await where.request();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }
      try {
        return await where.current();
      } catch (_) {
        return await where.lastKnown();
      }
    } catch (_) {
      return null;
    }
  }

  /// "Livré" (073): the shopper's four digits close the delivery.
  Future<void> _deliver(DeliveryJob job) async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) => const _CodeDialog(),
    );
    if (code == null) return;
    await _act(() => widget.courier.deliver(job.orderId, code),
        "Code refusé : demandez au client les 4 chiffres affichés dans sa commande.",
        say: (error) => error is HandoverRefused ? handoverRefusalLine(context, error) : null);
  }

  /// "Échec" (073): why the door did not open.
  Future<void> _fail(DeliveryJob job) async {
    final reason = await showMaraSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(context.tr('Pourquoi la livraison échoue ?'),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            for (final (key, label) in const [
              ('absent', 'Client absent'),
              ('unreachable', 'Client injoignable'),
              ('refused', 'Le client refuse la commande'),
              ('other', 'Autre raison'),
            ])
              ListTile(
                title: Text(context.tr(label)),
                onTap: () => Navigator.of(sheet).pop(key),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              child: Text(
                  context.tr('La commande est annulée et vous rapportez le colis à la boutique. La boutique et le client sont prévenus.'),
                  style: const TextStyle(fontSize: 13, color: ShopStyle.mist)),
            ),
          ],
        ),
      ),
    );
    if (reason == null) return;
    await _act(() => widget.courier.fail(job.orderId, reason),
        "L'échec n'a pas pu être enregistré.");
  }

  Future<void> _act(Future<void> Function() call, String failed,
      {String? Function(Object error)? say}) async {
    setState(() => _busy = true);
    try {
      await call();
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(say?.call(error) ?? context.tr(failed))));
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _pushOffer(BuildContext context,
          {EdgeInsets padding = const EdgeInsets.only(bottom: 16)}) =>
      PushOfferCard(
        notify: AppScope.maybeOf(context)?.notify,
        padding: padding,
        message: context.tr('Recevez les nouvelles livraisons même l\'application fermée.'),
      );

  Future<void> _open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final running = _mine.where((j) => j.isRunning).length;

    return ShopPage(
      title: context.tr('Espace livreur'),
      leading: IconButton(
        tooltip: context.tr('Les vitrines'),
        icon: const Icon(Icons.arrow_back),
        onPressed: () => context.go(Routes.directory),
      ),
      trailing: _status != null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // The courier's own bell (115): the dossier, the board's new
                // jobs, a course cancelled, the cash confirmed.
                if (AppScope.maybeOf(context) case final app?)
                NotificationBell(
                  notify: app.notify,
                  scope: NotifyScope.courier,
                  listRoute: Routes.courierNotifications,
                ),
                if (_status == 'approved')
                IconButton(
                  tooltip: context.tr('Actualiser'),
                  icon: const Icon(Icons.refresh),
                  onPressed: _loading || _busy ? null : _load,
                ),
              ],
            )
          : null,
      body: _loading
          ? ShopSkeleton.list(rows: 3)
          : _error != null
              ? ShopNotice(
                  text: _error!,
                  action: OutlinedButton(
                      onPressed: _load, child: Text(context.tr('Réessayer'))),
                )
              : switch (_status) {
                  // Becoming one is a dossier now (112), on its own page.
                  null => _Pitch(onStart: () => context.go(Routes.becomeCourier)),
                  'pending' => ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        _pushOffer(context),
                        ShopNotice(
                          text: context.tr('Votre inscription est à l\'étude. La plateforme vous préviendra dès qu\'elle est validée.'),
                          action: OutlinedButton(
                            onPressed: () => context.go(Routes.becomeCourier),
                            child: Text(context.tr('Voir ma demande')),
                          ),
                        ),
                      ],
                    ),
                  'suspended' => ShopNotice(
                      text: context.tr('Votre accès livreur est suspendu. Contactez la plateforme.'),
                    ),
                  // The strips scroll away with the lists and the tabs stay
                  // pinned (UI audit K-1): at large text on a small phone
                  // the strips alone were taller than the screen, and the
                  // lists got no room at all.
                  _ => NestedScrollView(
                        key: const Key('courier-board'),
                        headerSliverBuilder: (context, _) => [
                          SliverToBoxAdapter(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                // The ring on a moto in traffic (115): a job
                                // on the board reaches a closed app once this
                                // device is in the book — offered until it is.
                                _pushOffer(context,
                                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16)),
                                // What today paid (062): the one strip on the
                                // page a courier reads before anything else.
                                // One strip per money (144): a run for a
                                // Paris shop is never added to francs.
                                for (final g in earningsByCurrency(_earnings,
                                    _mine.isNotEmpty ? _mine.first.currency : 'XOF').entries)
                                  _EarningsStrip(
                                      key: Key('courier-earnings-${g.key}'),
                                      earnings: g.value,
                                      currency: g.key),
                                if (_cash.isNotEmpty) _CashStrip(cash: _cash),
                                // The cap (146): what is in hand, and the
                                // most a courier carries at once.
                                for (final c in _cap)
                                  if (c.cap != null) _CashCapStrip(cap: c),
                              ],
                            ),
                          ),
                          SliverPersistentHeader(
                            pinned: true,
                            delegate: _PinnedTabs(
                              Material(
                                color: ShopStyle.paper,
                                child: TabBar(controller: tabs, tabs: [
                                  Tab(
                                      text:
                                          '${context.tr('Disponibles')}${_board.isEmpty ? '' : ' (${_board.length})'}'),
                                  Tab(
                                      text:
                                          '${context.tr('Mes courses')}${running == 0 ? '' : ' ($running)'}'),
                                ]),
                              ),
                            ),
                          ),
                        ],
                        body: TabBarView(controller: tabs, children: [
                              _JobList(
                                jobs: _board,
                                // 122: with neither a position nor a city,
                                // the server cannot tell what is near.
                                empty: _here == null && _reach?.city.isEmpty == true
                                    ? context.tr('Activez la position pour voir les livraisons proches')
                                    : context.tr('Aucune livraison à prendre pour le moment. Revenez un peu plus tard.'),
                                busy: _busy,
                                onOpen: _open,
                                actionsFor: (job) => [
                                  FilledButton(
                                    onPressed: _busy
                                        ? null
                                        : () => _act(
                                            () => widget.courier
                                                .take(job.orderId),
                                            'Trop tard : un autre livreur '
                                            "l'a prise.",
                                            // The cash cap (146), in its words.
                                            say: (error) {
                                              final said = describeError(error);
                                              final fr = error is PostgrestException ? error.message : '';
                                              return CashCap.isRefusal(fr) ? said : null;
                                            }),
                                    child: Text(context.tr('J\'accepte')),
                                  ),
                                ],
                              ),
                              _JobList(
                                jobs: _mine,
                                empty: context.tr('Aucune course. Prenez-en une dans Disponibles.'),
                                busy: _busy,
                                onOpen: _open,
                                actionsFor: (job) => switch (job.status) {
                                  'ready' => [
                                      // The course on a map: my dot, the
                                      // shop, the door, and the leg ahead.
                                      OutlinedButton.icon(
                                        onPressed: () => context.push(
                                            Routes.courierJob(job.orderId)),
                                        icon: const Icon(Icons.map_outlined,
                                            size: 18),
                                        label: Text(context.tr('Carte')),
                                      ),
                                      FilledButton(
                                        onPressed: _busy
                                            ? null
                                            : () => _act(
                                                () => widget.courier.mark(
                                                    job.orderId, 'in_transit'),
                                                "Le retrait n'a pas pu être enregistré."),
                                        child: Text(context.tr('Colis récupéré')),
                                      ),
                                      OutlinedButton(
                                        onPressed: _busy
                                            ? null
                                            : () => _act(
                                                () => widget.courier
                                                    .release(job.orderId),
                                                'Cette course ne peut plus être remise.'),
                                        child: Text(context.tr('Remettre')),
                                      ),
                                    ],
                                  'in_transit' => [
                                      OutlinedButton.icon(
                                        onPressed: () => context.push(
                                            Routes.courierJob(job.orderId)),
                                        icon: const Icon(Icons.map_outlined,
                                            size: 18),
                                        label: Text(context.tr('Carte')),
                                      ),
                                      FilledButton(
                                        onPressed:
                                            _busy ? null : () => _deliver(job),
                                        child: Text(context.tr('Livré')),
                                      ),
                                      OutlinedButton(
                                        onPressed:
                                            _busy ? null : () => _fail(job),
                                        child: Text(context.tr('Échec')),
                                      ),
                                    ],
                                  _ => const [],
                                },
                              ),
                            ]),
                      ),
                },
    );
  }
}

/// The two tabs, pinned at the top of the board while the strips above
/// them scroll away (K-1).
class _PinnedTabs extends SliverPersistentHeaderDelegate {
  _PinnedTabs(this.child);

  final Widget child;

  static const double _height = 46;

  @override
  double get minExtent => _height;
  @override
  double get maxExtent => _height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) =>
      SizedBox.expand(child: child);

  @override
  bool shouldRebuild(_PinnedTabs old) => old.child != child;
}

/// Today, this week, this month — courses, money, kilometres — on the
/// stone band the street uses for what matters most. Today is written
/// large; the week and the month sit beside it in small type.
class _EarningsStrip extends StatelessWidget {
  const _EarningsStrip({super.key, required this.earnings, required this.currency});

  final List<CourierEarnings> earnings;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final money = moneyFormat(currency);
    final today = earnings.where((e) => e.period == 'today').firstOrNull;
    final rest = earnings.where((e) => e.period != 'today').toList();
    // A small phone or large text: the week and the month go under today,
    // side by side, rather than squeezing today to a letter a line (K-1).
    final compact = MediaQuery.sizeOf(context).width < 400 ||
        MediaQuery.textScalerOf(context).scale(10) > 11.5;
    Widget period(CourierEarnings e, {required bool start}) => Column(
          crossAxisAlignment: start ? CrossAxisAlignment.start : CrossAxisAlignment.end,
          children: [
            Text(context.tr(CourierEarnings.label(e.period)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: ShopStyle.mist)),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: start ? Alignment.centerLeft : Alignment.centerRight,
              child: Text(money.format(e.net),
                  maxLines: 1,
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: ShopStyle.ink)),
            ),
            Text('${e.courses} · ${e.km.toStringAsFixed(0)} km',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: ShopStyle.mist)),
          ],
        );
    final todayBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.tr('AUJOURD\'HUI'),
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.4,
                          color: ShopStyle.mist)),
                  const SizedBox(height: 2),
        // What the courier keeps (067): the fees minus the platform's part,
        // said beside it so settlement day never surprises. One line, the
        // amount whole: it shrinks rather than breaks.
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(money.format(today?.net ?? 0),
              key: const Key('courier-today'),
              maxLines: 1,
              style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                  color: ShopStyle.ink)),
        ),
        Text(
            '${(today?.courses ?? 0) > 1 ? context.tr('{n} courses', {'n': today!.courses}) : context.tr('{n} course', {'n': today?.courses ?? 0})}'
            ' · ${context.fixed(today?.km ?? 0, 1)} km'
            '${(today?.share ?? 0) > 0 ? ' · ${context.tr('part Marakaj {amount}', {'amount': money.format(today!.share)})}' : ''}',
            style: const TextStyle(fontSize: 13, color: ShopStyle.mist)),
      ],
    );
    return ColoredBox(
      color: ShopStyle.stone,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
        child: compact
            ? Column(
                key: const Key('courier-earnings-compact'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  todayBlock,
                  if (rest.isNotEmpty) const SizedBox(height: 10),
                  if (rest.isNotEmpty)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var k = 0; k < rest.length; k++) ...[
                          if (k > 0) const SizedBox(width: 16),
                          Expanded(child: period(rest[k], start: true)),
                        ],
                      ],
                    ),
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(child: todayBlock),
                  for (final e in rest)
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.only(left: 18),
                        child: period(e, start: false),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

/// The courier's tally by money (144), francs CFA first: a row with no
/// money (062's tally, before 140) is in [fallback], the courier's own.
Map<String, List<CourierEarnings>> earningsByCurrency(
    List<CourierEarnings> earnings, String fallback) {
  final out = <String, List<CourierEarnings>>{};
  for (final e in earnings) {
    (out[e.currency ?? fallback] ??= []).add(e);
  }
  final keys = out.keys.toList()
    ..sort((a, b) => a == b
        ? 0
        : a == 'XOF'
            ? -1
            : b == 'XOF'
                ? 1
                : a.compareTo(b));
  return {for (final k in keys) k: out[k]!};
}

/// What being a livreur is, for somebody who is not one yet.
class _Pitch extends StatelessWidget {
  const _Pitch({required this.onStart});

  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        ColoredBox(
          color: ShopStyle.stone,
          child: ShopWidth(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr('Livrez pour les\nboutiques du quartier.'),
                  style: const TextStyle(
                      fontSize: 30,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.6,
                      color: ShopStyle.ink),
                ),
                const SizedBox(height: 12),
                Text(
                  context.tr('Les boutiques préparent des commandes à livrer. Vous les prenez quand vous voulez, vous encaissez le montant à la porte et vous réglez la boutique. La plateforme valide chaque livreur avant sa première course.'),
                  style: const TextStyle(
                      fontSize: 16, height: 1.45, color: ShopStyle.ink),
                ),
                const SizedBox(height: 22),
                FilledButton(
                  key: const Key('courier-become'),
                  onPressed: onStart,
                  child: Text(context.tr('Devenir livreur')),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _JobList extends StatelessWidget {
  const _JobList({
    required this.jobs,
    required this.empty,
    required this.busy,
    required this.onOpen,
    required this.actionsFor,
  });

  final List<DeliveryJob> jobs;
  final String empty;
  final bool busy;
  final Future<void> Function(String url) onOpen;
  final List<Widget> Function(DeliveryJob) actionsFor;

  @override
  Widget build(BuildContext context) {
    if (jobs.isEmpty) {
      return ShopNotice(text: empty);
    }
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        ShopWidth(
          child: Column(
            children: [
              const SizedBox(height: 20),
              for (final job in jobs)
                _JobCard(
                    job: job, onOpen: onOpen, actions: actionsFor(job)),
              const SizedBox(height: 32),
            ],
          ),
        ),
      ],
    );
  }
}

/// One course: collect here, bring there, collect this much.
class _JobCard extends StatelessWidget {
  const _JobCard({
    required this.job,
    required this.onOpen,
    required this.actions,
  });

  final DeliveryJob job;
  final Future<void> Function(String url) onOpen;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final money = moneyFormat(job.currency);
    final when = DateFormat('HH:mm', intlLocale()).format(job.createdAt);
    final phone = (job.phone ?? '').trim();
    final done = job.status != null && !job.isRunning;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        border: Border.all(color: ShopStyle.line),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Opacity(
        opacity: done ? 0.55 : 1,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(job.shopName,
                      style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: ShopStyle.ink)),
                ),
                Flexible(
                  child: Text('$when · ${money.format(job.total)}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: ShopStyle.ink)),
                ),
              ],
            ),
            if (job.ownShop || job.toShopKm != null) ...[
              const SizedBox(height: 4),
              Text(
                [
                  if (job.ownShop) context.tr('Votre boutique'),
                  if (job.toShopKm != null)
                    context.tr('à {km} km de vous', {'km': context.fixed(job.toShopKm!, 1)}),
                ].join(' · '),
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: job.ownShop ? ShopStyle.ink : ShopStyle.mist),
              ),
            ],
            const SizedBox(height: 10),
            _Leg(
              icon: Icons.storefront_outlined,
              label: context.tr('Retirer'),
              place: (job.shopAddress ?? '').trim().isEmpty
                  ? job.shopName
                  : job.shopAddress!.trim(),
              onRoute: job.shopHasPin
                  ? () => onOpen(directionsUrl(job.shopLat!, job.shopLng!))
                  : null,
            ),
            const SizedBox(height: 6),
            _Leg(
              icon: Icons.home_outlined,
              label: context.tr('Livrer'),
              place: (job.dropAddress ?? '').trim().isEmpty
                  ? context.tr('Adresse chez le client')
                  : job.dropAddress!.trim(),
              // The customer pinned their door (058): the itinerary goes to
              // the pin, not to a guess at the written address.
              onRoute: job.hasDropPin
                  ? () => onOpen(directionsUrl(job.dropLat!, job.dropLng!))
                  : null,
            ),
            if (job.customerName != null || phone.isNotEmpty) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      [
                        if (job.customerName != null) job.customerName!,
                        if (phone.isNotEmpty) phone,
                      ].join(' · '),
                      style: const TextStyle(
                          fontSize: 14, color: ShopStyle.mist),
                    ),
                  ),
                  if (phone.isNotEmpty) ...[
                    IconButton(
                      tooltip: context.tr('Appeler'),
                      icon: const Icon(Icons.call_outlined, size: 20),
                      onPressed: () => onOpen('tel:$phone'),
                    ),
                    if (whatsappUrl(phone) != null)
                      IconButton(
                        tooltip: context.tr('WhatsApp'),
                        icon: const Icon(Icons.chat_outlined, size: 20),
                        onPressed: () => onOpen(whatsappUrl(phone)!),
                      ),
                  ],
                ],
              ),
            ],
            const SizedBox(height: 6),
            // What the run pays (061), before the courier takes it: the
            // fee and the distance it was priced on. A far job is worth
            // taking when its price says so, instead of rotting on the board.
            Text(
                job.deliveryFee == null
                    ? context.tr('Course : prix à convenir')
                    : 'Course : ${money.format(job.deliveryFee!)}'
                        '${job.distanceKm == null ? '' : ' · ${context.fixed(job.distanceKm!, 1)} km'}',
                style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: ShopStyle.ink)),
            const SizedBox(height: 4),
            Text(
                job.isPaid
                    ? (job.deliveryFee == null
                        ? context.tr('Marchandise déjà payée ({how}) — seule la course est à encaisser',
                            {'how': context.tr(paymentLabel(job.paymentMethod))})
                        : context.tr('Marchandise déjà payée ({how}) — à encaisser : {fee} (course)', {
                            'how': context.tr(paymentLabel(job.paymentMethod)),
                            'fee': money.format(job.deliveryFee!),
                          }))
                    : job.deliveryFee == null
                        ? context.tr('À encaisser à la porte : {amount}',
                            {'amount': money.format(job.total)})
                        : context.tr('À encaisser à la porte : {amount} (dont course {fee})', {
                            'amount': money.format(job.total + job.deliveryFee!),
                            'fee': money.format(job.deliveryFee!),
                          }),
                style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: ShopStyle.mist)),
            if (done) ...[
              const SizedBox(height: 6),
              Text(
                  job.status == 'delivered'
                      ? context.tr('Livrée')
                      : context.tr('Terminée ({status})', {'status': job.status}),
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: ShopStyle.mist)),
            ],
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(spacing: 10, runSpacing: 8, children: actions),
            ],
          ],
        ),
      ),
    );
  }
}

class _Leg extends StatelessWidget {
  const _Leg({
    required this.icon,
    required this.label,
    required this.place,
    this.onRoute,
  });

  final IconData icon;
  final String label;
  final String place;
  final VoidCallback? onRoute;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: ShopStyle.mist),
        const SizedBox(width: 8),
        Expanded(
          child: Text(context.tr('{label} : {place}', {'label': label, 'place': place}),
              style: const TextStyle(fontSize: 15, color: ShopStyle.ink)),
        ),
        if (onRoute != null)
          TextButton(onPressed: onRoute, child: Text(context.tr('Itinéraire'))),
      ],
    );
  }
}


/// The four digits the shopper sees in their order (073).
class _CodeDialog extends StatefulWidget {
  const _CodeDialog();

  @override
  State<_CodeDialog> createState() => _CodeDialogState();
}

class _CodeDialogState extends State<_CodeDialog> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      // The keyboard up on a small phone: the dialog scrolls (A6).
      scrollable: true,
      title: Text(context.tr('Code du client')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.tr('Demandez au client les 4 chiffres affichés dans sa commande : ils prouvent que le colis est bien arrivé.')),
          const SizedBox(height: 12),
          TextField(
            controller: _code,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: 4,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 28, letterSpacing: 10),
            decoration: const InputDecoration(
                border: OutlineInputBorder(), counterText: ''),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('Annuler')),
        ),
        FilledButton(
          onPressed: _code.text.trim().length == 4
              ? () => Navigator.of(context).pop(_code.text.trim())
              : null,
          child: Text(context.tr('Valider la livraison')),
        ),
      ],
    );
  }
}

/// The shops' money in the courier's pocket (073): one line, the detail on
/// a tap. The course stays the courier's; the goods' price is the shop's.
class _CashStrip extends StatelessWidget {
  const _CashStrip({required this.cash});

  final List<CashHeld> cash;

  @override
  Widget build(BuildContext context) {
    // Per money (144): a Paris shop's euros are never added to francs.
    final totals = <String, double>{};
    final shops = <(String, String), double>{};
    for (final c in cash) {
      totals[c.currency] = (totals[c.currency] ?? 0) + c.total;
      shops[(c.shopName, c.currency)] = (shops[(c.shopName, c.currency)] ?? 0) + c.total;
    }
    final total = [
      for (final t in totals.entries) moneyFormat(t.key).format(t.value),
    ].join(' + ');
    return Material(
      color: ShopStyle.paper,
      child: InkWell(
        onTap: () => showMaraSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (_) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(context.tr('À remettre aux boutiques'),
                      style:
                          const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
                for (final e in shops.entries)
                  ListTile(
                    title: Text(e.key.$1),
                    trailing: Text(moneyFormat(e.key.$2).format(e.value),
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                  child: Text(
                      context.tr('La boutique confirme dans Marakaj quand elle a reçu l\'argent ; la ligne disparaît alors d\'ici.'),
                      style: const TextStyle(fontSize: 13, color: ShopStyle.mist)),
                ),
              ],
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
          child: Row(
            children: [
              const Icon(Icons.payments_outlined, size: 20, color: ShopStyle.ink),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                    context.tr('À remettre aux boutiques : {amount}', {'amount': total}),
                    style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: ShopStyle.ink)),
              ),
              const Icon(Icons.chevron_right, color: ShopStyle.mist),
            ],
          ),
        ),
      ),
    );
  }
}

/// « Espèces en main : 30 000 FCFA sur 50 000 FCFA » (146): the shops'
/// money in the courier's hands against the most they may carry, with a
/// bar; full, it says what to do.
class _CashCapStrip extends StatelessWidget {
  const _CashCapStrip({required this.cap});

  final CashCap cap;

  @override
  Widget build(BuildContext context) {
    final money = moneyFormat(cap.currency);
    final limit = cap.cap!;
    final share = limit <= 0 ? 0.0 : (cap.held / limit).clamp(0.0, 1.0);
    final full = cap.held >= limit;
    return Container(
      key: Key('courier-cash-cap-${cap.currency}'),
      color: ShopStyle.paper,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr('Espèces en main : {held} sur {cap} au plus',
                {'held': money.format(cap.held), 'cap': money.format(limit)}),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: ShopStyle.ink),
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: share,
              minHeight: 6,
              backgroundColor: ShopStyle.line,
              color: full ? Theme.of(context).colorScheme.error : ShopStyle.ink,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            full
                ? context.tr('Plafond atteint : remettez l\'argent aux boutiques avant une nouvelle course payée en espèces.')
                : context.tr('Une course payée en espèces qui dépasserait ce plafond ne peut pas être prise. Les courses déjà payées par Wave ne comptent pas.'),
            style: TextStyle(
                fontSize: 13,
                color: full ? Theme.of(context).colorScheme.error : ShopStyle.mist),
          ),
        ],
      ),
    );
  }
}

/// What the courier reads when the door refuses the code (127).
String handoverRefusalLine(BuildContext context, HandoverRefused refused) {
  if (refused.blocked) {
    return context.tr('Trop de codes faux : cette livraison est bloquée. Appelez la boutique.');
  }
  if (refused.locked) {
    return context.tr(
        'Trop de codes faux : cette livraison est bloquée {n} min. La boutique est prévenue.',
        {'n': refused.minutes ?? 15});
  }
  final left = refused.left ?? 0;
  return left == 1
      ? context.tr('Code incorrect : demandez au client les 4 chiffres de sa commande (1 essai avant blocage).')
      : context.tr('Code incorrect : demandez au client les 4 chiffres de sa commande ({n} essais avant blocage).',
          {'n': left});
}
