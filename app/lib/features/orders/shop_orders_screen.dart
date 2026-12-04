import 'dart:async';

import '../../core/theme/kaj_card.dart';
import 'package:flutter/material.dart';

import 'package:intl/intl.dart';

import '../../core/nav/url_tabs.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/auth/models.dart';
import '../../core/format/money.dart';
import '../../core/nav/app_scope.dart';
import '../../core/notify/alert_tone.dart';
import '../../core/orders/orders.dart';
import '../../core/retail/fraud_guards.dart';
import '../../core/retail/retail_repository.dart';
import '../../core/errors.dart' show describeError;
import '../common/owned_controller.dart';
import '../../core/storefront/storefront_repository.dart';
import '../../core/theme/mara_mark.dart';
import '../storefront/shop_skeleton.dart';
import 'package:kaj_app/core/l10n/tr.dart';
import '../../core/orders/booking.dart';
import 'booking_words.dart';
import 'order_walkthrough.dart';
import '../../core/notify/bell_room.dart';
import '../common/keyboard_sheet.dart';
import '../common/attention_banner.dart';
import 'package:kaj_app/core/theme/mara_sheet.dart';
import '../../core/format/money_text.dart';
import '../../core/theme/app_bar_title.dart';
import '../home/place_sections.dart';
import 'package:kaj_app/features/common/phone_field.dart' show PhoneInput;

/// The shop's orders: who wants what, and the one button that moves each
/// one along. "À traiter" is what needs an answer or a hand; "Historique"
/// is everything that is done.
///
/// Accepting an order takes its articles off the shelf (101), and a
/// cancellation after that puts them back; refusing moves nothing. Handed
/// over or delivered, the order records its own sale on the server — the
/// till must not ring it again, and the list says so.
class ShopOrdersScreen extends StatefulWidget {
  const ShopOrdersScreen({super.key, required this.org, required this.retail, this.focusId, this.guards});

  final OrgSummary org;
  final RetailRepository retail;

  /// « Bloquer ce client » (146); the retail server's unless a test gives one.
  final FraudGuardsRepository? guards;

  /// The order a notification opened (125: `?commande=<id>`): its next
  /// step opens by itself once the list is read.
  final String? focusId;

  @override
  State<ShopOrdersScreen> createState() => _ShopOrdersScreenState();
}

class _ShopOrdersScreenState extends State<ShopOrdersScreen>
    with SingleTickerProviderStateMixin, UrlTabsMixin {
  @override
  List<String> get tabSlugs => const ['a-traiter', 'historique'];

  List<ShopOrder> _orders = const [];

  /// Whether [_orders] has been read once: before that, every order is
  /// "unseen" and none of them is news.
  bool _listed = false;

  /// How long each open order has sat, and which are stuck (073).
  Map<String, OrderClock> _clocks = const {};

  /// Cash couriers hold for the shop (073).
  List<CashOwed> _cash = const [];
  bool _loading = true;
  String? _error;
  String? _busyId;

  /// The clocks move on their own: a quiet re-read every minute.
  Timer? _poll;

  /// A new or moved order arrives as it happens (074).
  void Function()? _unwatch;
  Timer? _settle;

  @override
  void initState() {
    super.initState();
    _load();
    _unwatch = widget.retail.watchOrders(widget.org.id, () {
      // A burst of changes (the order, then its event) is one re-read.
      _settle?.cancel();
      _settle = Timer(const Duration(milliseconds: 600), () {
        if (mounted && _busyId == null) _load(silent: true);
      });
    });
    _poll = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted && !_loading && _busyId == null) _load(silent: true);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _settle?.cancel();
    _unwatch?.call();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    setState(() {
      if (!silent) _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        widget.retail.shopOrders(widget.org.id),
        // The clocks and the cash are lines on the cards, not the page: if
        // they fail, the orders still show.
        widget.retail
            .orderClocks(widget.org.id)
            .catchError((_) => const <String, OrderClock>{}),
        widget.retail
            .cashOwed(widget.org.id)
            .catchError((_) => const <CashOwed>[]),
      ]);
      if (!mounted) return;
      // A quiet re-read that brings an order this list has never shown is
      // a new order: the phone rings as Compte › Préférences says.
      final fresh = results[0] as List<ShopOrder>;
      final seen = {for (final o in _orders) o.id};
      if (silent && _listed && fresh.any((o) => !seen.contains(o.id))) {
        unawaited(AlertTone.ring());
      }
      _listed = true;
      setState(() {
        _orders = fresh;
        _clocks = results[1] as Map<String, OrderClock>;
        _cash = results[2] as List<CashOwed>;
        _loading = false;
      });
      _openFocus();
    } catch (error) {
      if (!mounted) return;
      if (silent) return;
      setState(() {
        _error = AuthRepository.describeError(error);
        _loading = false;
      });
    }
  }

  bool _focusOpened = false;

  /// Another notification opened while Commandes is already on screen (the
  /// router keeps this page and hands it the new `?commande=`): that order
  /// opens in its turn — read again first when the list does not have it.
  @override
  void didUpdateWidget(covariant ShopOrdersScreen old) {
    super.didUpdateWidget(old);
    if (old.focusId == widget.focusId) return;
    _focusOpened = false;
    if (_loading || widget.focusId == null) return;
    _openFocus();
    if (!_focusOpened) {
      // Not inside the frame being built: the re-read sets state.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load(silent: true);
      });
    }
  }

  /// Once: the order the notification was about, at its step.
  void _openFocus() {
    if (_focusOpened || widget.focusId == null) return;
    final order = _orders.where((o) => o.id == widget.focusId).firstOrNull;
    if (order == null) return;
    _focusOpened = true;
    if (stageAction(order).isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _busyId == null) _walk(order);
    });
  }

  Future<void> _setPaid(ShopOrder order, bool paid) async {
    setState(() => _busyId = order.id);
    try {
      await widget.retail.setOrderPaid(order.id, paid);
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AuthRepository.describeError(error))));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  /// One step at a time (115): the order's walkthrough at its stage —
  /// answer, prepare, hand over, paid. The list is read again however it
  /// was left: a stage may have been written before.
  Future<void> _walk(ShopOrder order) async {
    await OrderWalkthrough.open(context,
        org: widget.org, retail: widget.retail, order: order);
    if (mounted) await _load(silent: true);
  }

  /// « Bloquer ce client » (batch 151): one question, a reason if the
  /// owner wants one, and the shopper can no longer order here. Never
  /// told « bloqué »: the vitrine only says it does not take the order
  /// for now. Undone in Réglages › Clients bloqués.
  Future<void> _block(ShopOrder order) async {
    final messenger = ScaffoldMessenger.of(context);
    final reason = await showDialog<String>(
      context: context,
      builder: (dialog) => OwnedController(
        builder: (context, controller) => AlertDialog(
          key: const Key('block-confirm'),
          scrollable: true,
          icon: const Icon(Icons.block_outlined),
          title: Text(context.tr('Bloquer {name} ?', {'name': order.customerName})),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.org.isAssociation
                  ? context.tr(
                      'Cette personne ne pourra plus vous faire de demande. Elle n\'est pas prévenue : elle lit seulement que vous ne prenez pas sa demande pour le moment. Vous pouvez la débloquer dans Réglages › Personnes bloquées.')
                  : context.tr(
                      'Ce client ne pourra plus commander chez vous. Il n\'est pas prévenu : il lit seulement que vous ne prenez pas sa commande pour le moment. Vous pouvez le débloquer dans Réglages › Clients bloqués.')),
              const SizedBox(height: 12),
              TextField(
                key: const Key('block-reason'),
                controller: controller,
                maxLength: 200,
                decoration: InputDecoration(
                  labelText: context.tr('Pourquoi ? (facultatif, pour vous seul)'),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(context.tr('Annuler')),
            ),
            FilledButton(
              key: const Key('block-yes'),
              onPressed: () => Navigator.of(context).pop(controller.text),
              child: Text(context.tr('Bloquer')),
            ),
          ],
        ),
      ),
    );
    if (reason == null || !mounted) return;
    final done = widget.org.isAssociation
        ? context.tr('{name} ne peut plus vous faire de demande.', {'name': order.customerName})
        : context.tr('{name} ne peut plus commander chez vous.', {'name': order.customerName});
    final soon = context.tr('Bloquer un client arrive avec la prochaine mise à jour du serveur.');
    setState(() => _busyId = order.id);
    try {
      await (widget.guards ?? widget.retail.guards).blockCustomer(order.id, reason: reason);
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } catch (error) {
      messenger.showSnackBar(SnackBar(
          content: Text(isGuardMissing(error) ? soon : describeError(error))));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  /// "Je livre moi-même" (073): nobody took it; the shop carries it.
  Future<void> _deliverSelf(ShopOrder order) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('Livrer vous-même ?')),
        content: Text(context.tr('La commande de {customerName} passe « en route ». Vous encaissez la livraison ; marquez-la livrée une fois remise.', {'customerName': order.customerName})),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(context.tr('Retour'))),
          FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(context.tr('Je livre moi-même'))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busyId = order.id);
    try {
      await widget.retail.deliverSelf(order.id);
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AuthRepository.describeError(error))));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _showCash() async {
    final changed = await showMaraSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _CashSheet(cash: _cash, retail: widget.retail),
    );
    if (changed == true) await _load();
  }

  Future<void> _showCouriers() async {
    await showMaraSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _CouriersSheet(orgId: widget.org.id, retail: widget.retail),
    );
  }

  Future<void> _open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// Why « Commandes » (« Demandes ») has a red number (122): the orders
  /// and bookings not answered yet, each with « Répondre ».
  Widget? _waiting(BuildContext context, List<ShopOrder> open) {
    // A booking whose other time waits for the customer (125) is answered.
    final pending = [
      for (final o in open)
        if (o.status == 'pending' && !o.awaitsCustomer) o,
    ];
    if (pending.isEmpty) return null;
    final n = pending.length;
    final bookings = pending.where((o) => o.isBooking).length;
    final asked = widget.org.profile == 'association' ||
        widget.org.profile == 'church' ||
        (bookings > 0 && bookings < n);
    final String title;
    if (asked) {
      title = n == 1
          ? context.tr('1 demande attend votre réponse')
          : context.tr('{n} demandes attendent votre réponse', {'n': n});
    } else if (bookings == n) {
      title = n == 1
          ? context.tr('1 réservation attend votre réponse')
          : context.tr('{n} réservations attendent votre réponse', {'n': n});
    } else {
      title = n == 1
          ? context.tr('1 commande attend votre réponse')
          : context.tr('{n} commandes attendent votre réponse', {'n': n});
    }
    return AttentionBanner(
      key: const Key('orders-attention'),
      icon: Icons.inbox_outlined,
      title: title,
      stays: context.tr('Le chiffre rouge reste tant que vous n\'avez pas accepté ou refusé : ouvrir cette page ne l\'efface pas.'),
      items: [
        for (final o in pending)
          AttentionItem(
            id: o.id,
            label: o.customerName,
            detail: o.hasSlot
                ? bookingWhen(o.bookedFor!, context.trLanguage, short: true)
                : moneyFormat(o.currency).format(o.total),
            actionLabel: context.tr('Répondre'),
            onAction: _busyId == null ? () => _walk(o) : null,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final open = _orders.where((o) => o.isOpen).toList();
    final past = _orders.where((o) => !o.isOpen).toList();
    // « Commandes en ligne » hidden by Mara's switchboard (110): the vitrine
    // takes none; those already here are answered as before.
    final closed = AppScope.maybeOf(context)
            ?.session
            .accessFor(widget.org.id)
            .isHidden('online_orders') ??
        false;
    final cash = _cash.isEmpty
        ? null
        : _CashBanner(cash: _cash, onTap: _showCash);
    final waiting = _waiting(context, open);
    final header = [?waiting, ?cash];

    final tabBar = TabBar(controller: tabs, tabs: [
      Tab(text: '${context.tr('À traiter')}${open.isEmpty ? '' : ' (${open.length})'}'),
      Tab(text: context.tr('Historique')),
    ]);
    // The farm's Ventes › Commandes (134): the tabs under the place's
    // switch, not above it.
    final inPlace = SectionHost.of(context) != null;
    return Scaffold(
        appBar: SectionHost.appBar(context,
          // An association is asked for its services, not sold to (098).
          title: AppBarTitle(widget.org.profile == 'association' ||
                  widget.org.profile == 'church'
              ? context.tr('Demandes')
              : context.tr('Commandes')),
          actions: [
            // An association's services are booked, not carried (098).
            if (widget.org.isAdmin && !widget.org.isAssociation)
              IconButton(
                tooltip: context.tr('Mes livreurs'),
                onPressed: _showCouriers,
                icon: const Icon(Icons.sports_motorsports_outlined),
              ),
            IconButton(
              tooltip: context.tr('Actualiser'),
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
            bellRoom,
          ],
          bottom: inPlace ? null : tabBar,
        ),
        body: SectionHost.body(context, _withTabs(inPlace ? tabBar : null, _loading
            ? ShopSkeleton.list()
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          OutlinedButton(
                              onPressed: _load,
                              child: Text(context.tr('Réessayer'))),
                        ],
                      ),
                    ),
                  )
                : TabBarView(controller: tabs, children: [
                    _List(
                      orders: open,
                      empty: widget.org.isAssociation
                          ? context.tr('Aucune demande à traiter. Les demandes arrivent depuis votre vitrine.')
                          : context.tr('Aucune commande à traiter. Les clients commandent depuis votre vitrine.'),
                      busyId: _busyId,
                      onWalk: _walk,
                      onOpen: _open,
                      onSetPaid: _setPaid,
                      clocks: _clocks,
                      onDeliverSelf: _deliverSelf,
                      onBlock: widget.org.isAdmin ? _block : null,
                      asked: widget.org.isAssociation,
                      header: closed
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                ?waiting,
                                KajCard(
                                  key: const Key('orders-closed-note'),
                                  margin: const EdgeInsets.only(bottom: 12),
                                  child: ListTile(
                                    leading: const Icon(Icons.storefront_outlined),
                                    title: Text(context.tr('Commandes fermées pour le moment')),
                                    subtitle: Text(context.tr('Marakaj a fermé les commandes de votre vitrine : vos clients la regardent sans commander. Celles déjà reçues restent ici.')),
                                  ),
                                ),
                                ?cash,
                              ],
                            )
                          : header.isEmpty
                              ? null
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: header,
                                ),
                      // 101: the order books its own sale when it is done.
                      // An association has no till (134): nothing to say.
                      note: widget.org.isAssociation
                          ? null
                          : context.tr('La vente est enregistrée quand la commande est remise ou livrée — ne la passez pas à la caisse'),
                    ),
                    _List(
                      orders: past,
                      empty: widget.org.isAssociation
                          ? context.tr('Aucune demande passée pour le moment.')
                          : context.tr('Aucune commande passée pour le moment.'),
                      busyId: _busyId,
                      onWalk: _walk,
                      onOpen: _open,
                      onSetPaid: _setPaid,
                      clocks: _clocks,
                      onDeliverSelf: _deliverSelf,
                      onBlock: widget.org.isAdmin ? _block : null,
                      asked: widget.org.isAssociation,
                    ),
                  ]))),
    );
  }

  /// The tabs above the list, when they are not in the bar (134).
  static Widget _withTabs(TabBar? tabs, Widget body) => tabs == null
      ? body
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [tabs, Expanded(child: body)],
        );
}

class _List extends StatelessWidget {
  const _List({
    required this.orders,
    required this.empty,
    required this.busyId,
    required this.onWalk,
    required this.onOpen,
    required this.onSetPaid,
    this.clocks = const {},
    this.onDeliverSelf,
    this.header,
    this.note,
    this.onBlock,
    this.asked = false,
  });

  /// An association's requests: « Bloquer cette personne ».
  final bool asked;

  /// « Bloquer ce client » (batch 151): the business's admins only.
  final Future<void> Function(ShopOrder)? onBlock;

  /// One line above the cards, when there are any.
  final String? note;

  final Map<String, OrderClock> clocks;
  final Future<void> Function(ShopOrder)? onDeliverSelf;

  /// Above the cards: the cash couriers hold (073).
  final Widget? header;

  final List<ShopOrder> orders;
  final String empty;
  final String? busyId;
  final Future<void> Function(ShopOrder) onWalk;
  final Future<void> Function(String) onOpen;
  final Future<void> Function(ShopOrder, bool) onSetPaid;

  @override
  Widget build(BuildContext context) {
    if (orders.isEmpty && header == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(empty,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        ?header,
        if (note != null && orders.isNotEmpty)
          Padding(
            key: const Key('orders-sale-note'),
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.point_of_sale_outlined,
                    size: 20, color: maraBrown),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(note!,
                      style: const TextStyle(color: maraDeep, fontSize: 13)),
                ),
              ],
            ),
          ),
        for (final o in orders)
          _OrderCard(
            order: o,
            busy: busyId == o.id,
            onWalk: onWalk,
            onOpen: onOpen,
            onSetPaid: onSetPaid,
            clock: clocks[o.id],
            onDeliverSelf: onDeliverSelf,
            onBlock: onBlock,
            asked: asked,
          ),
      ],
    );
  }
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({
    required this.order,
    required this.busy,
    required this.onWalk,
    required this.onOpen,
    required this.onSetPaid,
    this.clock,
    this.onDeliverSelf,
    this.onBlock,
    this.asked = false,
  });

  final Future<void> Function(ShopOrder)? onBlock;

  /// An association's request: its menu blocks « cette personne », and a
  /// late one says the person waits, not « le client ».
  final bool asked;
  final OrderClock? clock;
  final Future<void> Function(ShopOrder)? onDeliverSelf;

  final ShopOrder order;
  final bool busy;
  final Future<void> Function(ShopOrder) onWalk;
  final Future<void> Function(String) onOpen;
  final Future<void> Function(ShopOrder, bool) onSetPaid;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final money = moneyFormat(order.currency);
    final when = DateFormat('EEE d MMM, HH:mm', intlLocale()).format(order.createdAt);
    final phone = (order.phone ?? '').trim();
    final whatsapp = whatsappUrl(order.phone);
    final action = stageAction(order);

    return KajCard(
      child: InkWell(
        key: Key('order-card-${order.id}'),
        borderRadius: BorderRadius.circular(16),
        onTap: action.isEmpty || busy ? null : () => onWalk(order),
        child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(order.customerName,
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700)),
                ),
                // Waiting for an answer: red, as the bar's number that
                // counts it (122). Another time proposed (125): the
                // customer's turn.
                if (order.awaitsCustomer)
                  Chip(
                    key: Key('order-awaits-${order.id}'),
                    label: Text(context.tr('En attente du client')),
                    visualDensity: VisualDensity.compact,
                  )
                else if (order.status == 'pending')
                  AttentionChip(
                      key: Key('order-waiting-${order.id}'),
                      label: context.tr('À répondre'))
                else
                  Chip(
                    key: Key('order-status-${order.id}'),
                    label: Text(shopOrderStatusWord(context, order)),
                    visualDensity: VisualDensity.compact,
                  ),
                // « Bloquer ce client » (batch 151), in the order's menu.
                if (onBlock != null)
                  PopupMenuButton<String>(
                    key: Key('order-menu-${order.id}'),
                    tooltip: context.tr('Plus d\'actions'),
                    icon: const Icon(Icons.more_vert, size: 20),
                    enabled: !busy,
                    onSelected: (_) => onBlock!(order),
                    itemBuilder: (menu) => [
                      PopupMenuItem(
                        key: Key('order-block-${order.id}'),
                        value: 'block',
                        child: ListTile(
                          leading: const Icon(Icons.block_outlined),
                          title: Text(asked
                              ? menu.tr('Bloquer cette personne')
                              : menu.tr('Bloquer ce client')),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            Text(
                '$when · ${context.tr(fulfilmentLabel(order.fulfilment, appointment: order.isBooking))} · '
                '${context.tr(paymentLabel(order.paymentMethod))}'
                '${order.isPaid ? context.tr(' · payé') : ''}',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            // « Rendez-vous demandé — mardi 14 oct., 10:00 » (125).
            if (order.hasSlot)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    const Icon(Icons.event_outlined, size: 18),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(shopBookingHeadline(context, order),
                          key: Key('order-slot-${order.id}'),
                          style: theme.textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
              ),
            // The state's clock (073): "Prête depuis 25 min".
            if (order.isOpen && clock?.since != null)
              Text(
                  '${shopOrderStatusWord(context, order)} ${clock!.sinceLabel()}'
                  '${clock!.selfDelivered ? context.tr(' · vous livrez') : ''}',
                  style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: clock!.stuck
                          ? theme.colorScheme.error
                          : theme.colorScheme.onSurfaceVariant)),
            if (!order.isOpen && (clock?.outcome ?? '').isNotEmpty)
              Text(context.tr('Livraison échouée : {why}', {'why': context.tr(deliveryOutcomeLabel(clock!.outcome))}),
                  style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.error)),
            if (clock?.stuck == true && !order.awaitsCustomer) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        switch (order.status) {
                          'pending' => asked
                              ? context.tr('La personne attend votre réponse.')
                              : context.tr('Le client attend votre réponse.'),
                          'ready' => context.tr('Aucun livreur ne l\'a prise. Appelez un de vos livreurs, ou livrez-la vous-même.'),
                          _ => context.tr('Cette livraison est en route depuis longtemps : appelez le livreur.'),
                        },
                        style: TextStyle(
                            color: theme.colorScheme.onErrorContainer)),
                    if (order.status == 'ready' &&
                        order.fulfilment == 'delivery' &&
                        onDeliverSelf != null) ...[
                      const SizedBox(height: 6),
                      FilledButton.tonalIcon(
                        onPressed: busy ? null : () => onDeliverSelf!(order),
                        icon: const Icon(Icons.directions_bike_outlined,
                            size: 18),
                        label: Text(context.tr('Je livre moi-même')),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            if (phone.isNotEmpty) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  // Gives way to its two buttons at large text (R-2).
                  Flexible(child: Text(phone, style: theme.textTheme.bodyMedium)),
                  IconButton(
                    tooltip: context.tr('Appeler'),
                    icon: const Icon(Icons.call_outlined, size: 20),
                    onPressed: () => onOpen('tel:$phone'),
                  ),
                  if (whatsapp != null)
                    IconButton(
                      tooltip: context.tr('WhatsApp'),
                      icon: const Icon(Icons.chat_outlined, size: 20),
                      onPressed: () => onOpen(whatsapp),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            for (final l in order.lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('${_qty(l.quantity)} × ${l.name}',
                          style: theme.textTheme.bodyMedium),
                    ),
                    // A service booked (098), not goods to prepare.
                    if (l.isService)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Container(
                          key: const Key('order-line-service'),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: maraCaramel.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(context.tr('Service'),
                              style: theme.textTheme.labelSmall
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                        ),
                      ),
                    Flexible(
                      child: MoneyText(money.format(l.total),
                          alignment: Alignment.centerRight,
                          style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant)),
                    ),
                  ],
                ),
              ),
            const Divider(height: 16),
            Row(
              children: [
                Expanded(
                    child: Text(context.tr('Total'),
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(fontWeight: FontWeight.w600))),
                // Whole on one line, shrunk if it must (R-1).
                Flexible(
                  child: MoneyText(money.format(order.total),
                      textKey: Key('order-total-${order.id}'),
                      alignment: Alignment.centerRight,
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            // What the courier collects for the run (061): the shop sees it
            // so a "why did he ask for 800?" has an answer at the counter.
            if (order.fulfilment == 'delivery')
              Text(
                  order.deliveryFee == null
                      ? context.tr('Livraison : prix à convenir avec le livreur')
                      : context.tr('Livraison : {fee} au livreur, à la porte',
                          {'fee': money.format(order.deliveryFee!)}),
                  style: theme.textTheme.bodySmall),
            if ((order.address ?? '').isNotEmpty) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(context.tr('Livraison : {address}', {'address': order.address}),
                        style: theme.textTheme.bodySmall),
                  ),
                  if (order.hasDropPin)
                    TextButton(
                      onPressed: () => onOpen(
                          directionsUrl(order.dropLat!, order.dropLng!)),
                      child: Text(context.tr('Itinéraire')),
                    ),
                ],
              ),
            ],
            if ((order.courierName ?? '').isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(context.tr('Livreur : {courierName}', {'courierName': order.courierName}),
                  style: theme.textTheme.bodySmall),
            ],
            if ((order.note ?? '').isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(context.tr('Note : {note}', {'note': order.note}), style: theme.textTheme.bodySmall),
            ],
            if (action.isNotEmpty || order.isOpen || order.isPaid) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // The order's next step, one screen at a time (115).
                  if (action.isNotEmpty)
                    FilledButton.icon(
                      key: Key('order-walk-${order.id}'),
                      onPressed: busy ? null : () => onWalk(order),
                      icon: const Icon(Icons.arrow_forward, size: 18),
                      label: Text(context.tr(action)),
                    ),
                  // The money's word lives beside the state's: the shop
                  // confirms a payment arrived, or unsays a mis-tap.
                  if (!order.isPaid && order.isOpen)
                    OutlinedButton.icon(
                      onPressed:
                          busy ? null : () => onSetPaid(order, true),
                      icon: const Icon(Icons.price_check_outlined, size: 18),
                      label: Text(context.tr('Paiement reçu')),
                    )
                  else if (order.isPaid)
                    TextButton(
                      onPressed:
                          busy ? null : () => onSetPaid(order, false),
                      child: Text(context.tr('Annuler le paiement')),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
      ),
    );
  }

  static String _qty(double q) =>
      q == q.roundToDouble() ? q.toInt().toString() : q.toString();
}


/// "Argent chez les livreurs" (073): one line above the orders.
class _CashBanner extends StatelessWidget {
  const _CashBanner({required this.cash, required this.onTap});

  final List<CashOwed> cash;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = cash.fold<double>(0, (s, c) => s + c.total);
    return KajCard(
      color: theme.colorScheme.tertiaryContainer,
      child: ListTile(
        leading: const Icon(Icons.payments_outlined),
        title: Text(
            context.tr('Argent chez les livreurs : {amount}',
                {'amount': moneyFormat(cash.first.currency).format(total)})),
        subtitle: Text(cash.length > 1
            ? context.tr('{n} commandes payées en espèces à la porte', {'n': cash.length})
            : context.tr('{n} commande payée en espèces à la porte', {'n': cash.length})),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}

class _CashSheet extends StatefulWidget {
  const _CashSheet({required this.cash, required this.retail});

  final List<CashOwed> cash;
  final RetailRepository retail;

  @override
  State<_CashSheet> createState() => _CashSheetState();
}

class _CashSheetState extends State<_CashSheet> {
  late final _left = [...widget.cash];
  String? _busy;
  bool _changed = false;

  Future<void> _received(CashOwed c) async {
    setState(() => _busy = c.orderId);
    try {
      await widget.retail.confirmCashReceived(c.orderId);
      // The sheet may have been closed while the call was out (R-3).
      if (!mounted) return;
      setState(() {
        _left.remove(c);
        _changed = true;
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AuthRepository.describeError(error))));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final day = DateFormat('d MMM, HH:mm', intlLocale());
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(context.tr('Argent chez les livreurs'),
                  style: theme.textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(context.tr('Touchez « Reçu » quand le livreur vous a remis l\'argent de la commande.'),
                  style: theme.textTheme.bodySmall),
              const SizedBox(height: 8),
              if (_left.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(context.tr('Tout est réglé.'), textAlign: TextAlign.center),
                ),
              for (final c in _left)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${c.courierName} · '
                      '${moneyFormat(c.currency).format(c.total)}'),
                  subtitle: Text([
                    if ((c.customerName ?? '').isNotEmpty) c.customerName!,
                    if (c.deliveredAt != null) day.format(c.deliveredAt!),
                    if ((c.courierPhone ?? '').isNotEmpty) c.courierPhone!,
                  ].join(' · ')),
                  trailing: FilledButton.tonal(
                    onPressed: _busy != null ? null : () => _received(c),
                    child: Text(context.tr('Reçu')),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The shop's own couriers (073): its ready orders are theirs for the first
/// minutes, before the street's.
class _CouriersSheet extends StatefulWidget {
  const _CouriersSheet({required this.orgId, required this.retail});

  final String orgId;
  final RetailRepository retail;

  @override
  State<_CouriersSheet> createState() => _CouriersSheetState();
}

class _CouriersSheetState extends State<_CouriersSheet> {
  final _phone = TextEditingController();
  List<OrgCourier> _list = const [];
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await widget.retail.orgCouriers(widget.orgId);
      if (mounted) setState(() => _list = list);
    } catch (_) {}
  }

  Future<void> _add() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.retail.addOrgCourier(widget.orgId, _phone.text);
      _phone.clear();
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = AuthRepository.describeError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(OrgCourier c) async {
    setState(() => _busy = true);
    try {
      await widget.retail.removeOrgCourier(widget.orgId, c.userId);
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = AuthRepository.describeError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return KeyboardSheet(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      // The fields scroll; the button stays above the keyboard (A6).
      footer: Row(
              children: [
                Expanded(
                  child: PhoneInput(
                    controller: _phone,
                    enabled: !_busy,
                    labelText: context.tr('Numéro du livreur'),
                    helperText: context.tr('Inscrit et validé comme livreur Marakaj'),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _busy ? null : _add,
                  child: Text(context.tr('Ajouter')),
                ),
              ],
            ),
      children: [
            Text(context.tr('Mes livreurs'), style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
                context.tr('Vos commandes prêtes leur sont proposées en premier, seuls, pendant 10 minutes ; ensuite à tous les livreurs Marakaj.'),
                style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            for (final c in _list)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.sports_motorsports_outlined),
                title: Text(c.name),
                subtitle: c.phone == null ? null : Text(c.phone!),
                trailing: IconButton(
                  tooltip: context.tr('Retirer {name}', {'name': c.name}),
                  icon: const Icon(Icons.close),
                  onPressed: _busy ? null : () => _remove(c),
                ),
              ),
            if (_error != null) ...[
              const SizedBox(height: 6),
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ],
      ],
    );
  }
}
