import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/access/plan_terms.dart';
import '../../core/pay/price_zone.dart';
import '../../core/access/store_rules.dart';
import '../../core/admin/admin_repository.dart';
import '../../core/auth/models.dart';
import '../../core/theme/kaj_card.dart';
import '../../core/theme/kaj_theme.dart';
import '../../core/theme/motion.dart';
import '../../core/nav/app_scope.dart';
import '../../core/theme/mara_mark.dart';
import '../account/pro_sheet.dart';
import '../cauris/cauri_icon.dart';
import '../cauris/unlock_sheet.dart';
import 'package:kaj_app/core/l10n/tr.dart';
import '../../core/notify/bell_room.dart';
import '../../core/pay/wave_pay.dart' show StoreStanding, StoreVerdict;
import 'store_billing.dart';
import 'store_panel.dart';
import 'store_watcher.dart';

/// Kaj and Kaj Pro, side by side (`/o/<id>/kaj-pro`).
///
/// The one door to Pro: the « Pro » strip on every page, every badged tool
/// and Compte open it. The month or year at the top, then what each plan
/// gives, row by row — what is free for everyone, what Pro adds, and the
/// limits Pro lifts — read from the platform's own terms (066), so the page
/// says exactly what the database will enforce. The foot is how to pay
/// (ProPayPanel): by card, by Wave, or by hand — except in the iPhone app,
/// which describes Pro and sells nothing ([sellsDigitalInApp]). Once the
/// platform sells Pro through the stores (130, [sellsProThroughStore]),
/// the store apps' foot is [StorePanel] instead: the App Store's or Google
/// Play's own month and year, never a card or Wave beside them.
class ProPlansScreen extends StatefulWidget {
  const ProPlansScreen({
    super.key,
    required this.org,
    required this.terms,
    required this.admin,
    this.cardButton,
    this.cardManage,
    this.stripeReturn,
    this.onPaid,
    this.storeBilling,
    this.storeVerify,
    this.storeStanding,
    this.storeWatcher,
  });

  final OrgSummary org;
  final PlanTerms terms;
  final AdminRepository admin;

  /// « Payer par carte » (Stripe), when the platform has opened it; given
  /// the period chosen at the top.
  final Widget Function(String period)? cardButton;

  /// For a Pro business paying by card: Stripe's page to change it.
  final Widget? cardManage;

  /// `?stripe=` on the way back from Stripe: 'ok' or 'annule'.
  final String? stripeReturn;

  /// Asked to read the business again once Stripe says it is paid (the
  /// webhook may land a few seconds after the owner).
  final VoidCallback? onPaid;

  /// The store's purchase, in the store apps (130); null elsewhere.
  final StoreBilling? storeBilling;

  /// The payments Worker's /store/verify.
  final Future<StoreVerdict> Function(StorePurchase purchase)? storeVerify;

  /// my_store_subscription().
  final Future<StoreStanding?> Function()? storeStanding;

  /// The app's store purchase listener, from its start (review S3).
  final StoreWatcher? storeWatcher;

  @override
  State<ProPlansScreen> createState() => _ProPlansScreenState();
}

/// A tool a Free business can open with cauris (085): its price, drawn in
/// the Free column with a lock.
class CaurisPrice {
  const CaurisPrice(this.cost);
  final int cost;
}

/// One line of the comparison: what it is, what Free gives, what Pro gives.
/// A null cell is « not included »; `true` is a tick; a string says how much;
/// a [CaurisPrice] says it opens for that many cauris.
class PlanRow {
  const PlanRow(this.label, this.free, this.pro);

  final String label;
  final Object? free;
  final Object? pro;
}

class _ProPlansScreenState extends State<ProPlansScreen> {
  String _period = 'year';
  final _timers = <Timer>[];

  /// An Événementiel's free numbers (182), read from the server.
  EventsPlanNumbers _events = EventsPlanNumbers.defaults;

  bool get _isEvents => widget.org.profile == 'events';

  @override
  void initState() {
    super.initState();
    if (_isEvents) {
      widget.admin.eventsPlanNumbers().then((n) {
        if (mounted) setState(() => _events = n);
      }, onError: (_) {});
    }
    final onPaid = widget.onPaid;
    if (widget.stripeReturn == 'ok' && !widget.org.isPro && onPaid != null) {
      for (final s in const [3, 10, 30]) {
        _timers.add(Timer(Duration(seconds: s), onPaid));
      }
    }
  }

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    super.dispose();
  }

  /// Tool → its cauris price for this business, when known (085).
  Map<String, int> get _costs {
    final states = AppScope.read(context)?.session.featuresFor(widget.org.id);
    if (states == null ||
        widget.org.profile == 'church' ||
        widget.org.profile == 'association') {
      return const {};
    }
    return {for (final e in states.tools.entries) e.key: e.value.cost};
  }

  String _money(int amount) =>
      '${NumberFormat.decimalPattern('fr_FR').format(amount)} F';

  /// Months offered by paying for the year, when the year costs less.
  int get _monthsOffered {
    final t = widget.terms;
    if (t.priceMonth <= 0) return 0;
    final saved = t.priceMonth * 12 - t.priceYear;
    return saved <= 0 ? 0 : (saved / t.priceMonth).floor();
  }

  static List<(String, List<PlanRow>)> rowsFor(PlanTerms t,
          {Map<String, int> costs = const {}, String profile = 'retail'}) =>
      ProPlansScreenRows.of(t, costs: costs, profile: profile);


  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // The free numbers of this business's kind (107), as the server holds it.
    final t = widget.terms.forProfile(widget.org.profile);
    final org = widget.org;
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final price = _period == 'year' ? t.priceYear : t.priceMonth;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: kMist);
    // The iPhone app sells no Pro (125): the comparison stays — what each
    // plan gives — with no period to choose, no price, no way to pay and
    // no Stripe page. Sold through the store (130), the store's panel says
    // its own prices: no period above it, no card, no Wave.
    final viaStore = sellsProThroughStore &&
        widget.storeBilling != null &&
        widget.storeVerify != null;
    final sells = sellsDigitalInApp && !sellsProThroughStore;

    return Scaffold(
      appBar: AppBar(actions: const [bellRoom], title: Text(context.tr('Marakaj Pro'))),
      body: ListView(
        padding: EdgeInsets.symmetric(horizontal: wide ? 48 : 20, vertical: 24),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.stripeReturn == 'ok' || widget.stripeReturn == 'annule') ...[
                    _Returned(
                      paid: widget.stripeReturn == 'ok',
                      active: org.isPro,
                    ),
                    const SizedBox(height: 18),
                  ],
                  Reveal(
                    child: Column(
                      children: [
                        Text(
                          org.isPro
                              ? context.tr('Vous êtes sur Marakaj Pro')
                              : context.tr('Faites grandir {name}', {'name': org.name}),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          org.isPro
                              ? context.tr('Tous les outils ci-dessous sont ouverts.')
                              : _isEvents
                                  ? context.tr('Vos cartes, Studio et les réponses de vos invités restent gratuits. Marakaj Pro ajoute les modèles Premium, l\'album des invités et la billetterie sans limite.')
                                  : context.tr('Marakaj reste gratuit pour le quotidien. Marakaj Pro ajoute la livraison, le paiement en ligne et les outils d\'une entreprise qui grandit.'),
                          textAlign: TextAlign.center,
                          style: muted,
                        ),
                      ],
                    ),
                  ),
                  if (!org.isPro && sells) ...[
                    const SizedBox(height: 22),
                    Center(
                      child: SegmentedButton<String>(
                        key: const Key('pro-period'),
                        segments: [
                          ButtonSegment(value: 'month', label: Text(context.tr('Mensuel'))),
                          ButtonSegment(
                            value: 'year',
                            // One month is « offert », in the singular: at 2 900 F a month and 29 900 F
                            // a year the year saves one month, and the button said « 1 mois offerts ».
                            label: Text(switch (_monthsOffered) {
                              0 => context.tr('Annuel'),
                              1 => context.tr('Annuel · 1 mois offert'),
                              _ => context.tr('Annuel · {_monthsOffered} mois offerts', {'_monthsOffered': _monthsOffered}),
                            }),
                          ),
                        ],
                        selected: {_period},
                        onSelectionChanged: (v) =>
                            setState(() => _period = v.first),
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),
                  _Header(
                    proPrice: org.isPro || !sells
                        ? null
                        // The business's zone price (139), in its zone's
                        // currency — what the card charges; FCFA before.
                        : '${t.proZones.isEmpty ? _money(price) : zonePriceText(t.proPriceFor(org.currency, year: _period == 'year').amount, t.proPriceFor(org.currency, year: _period == 'year').currency, language: context.trLanguage)} / ${_period == 'year' ? context.tr('an') : context.tr('mois')}',
                  ),
                  for (final (title, rows) in _isEvents ? ProPlansScreenRows.events(_events) : rowsFor(t, costs: _costs, profile: org.profile)) ...[
                    const SizedBox(height: 18),
                    ScrollReveal(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 6, left: 4),
                        child: Text(
                          context.tr(title).toUpperCase(),
                          style: theme.textTheme.labelMedium?.copyWith(
                            letterSpacing: 1.4,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    KajCard(
                      margin: EdgeInsets.zero,
                      child: Column(
                        children: [
                          for (final (i, r) in rows.indexed) ...[
                            if (i > 0) const Divider(height: 1),
                            _Row(row: r),
                          ],
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 28),
                  // Mara Pro complet, earned rather than paid (085).
                  if (!org.isPro && _costs['pro_all'] != null) ...[
                    _EarnIt(org: org, cost: _costs['pro_all']!, sells: sells || viaStore),
                    const SizedBox(height: 20),
                  ],
                  if (viaStore)
                    StorePanel(
                      org: org,
                      billing: widget.storeBilling!,
                      verify: widget.storeVerify!,
                      watcher: widget.storeWatcher,
                      standing: widget.storeStanding,
                      onPro: widget.onPaid,
                    ),
                  if (org.isPro && sells && widget.cardManage != null) widget.cardManage!,
                  if (!org.isPro && sells)
                    ProPayPanel(
                      org: org,
                      terms: t,
                      admin: widget.admin,
                      canRequest: org.isAdmin,
                      period: _period,
                      showFeatures: false,
                      top: widget.cardButton?.call(_period),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The way back from Stripe: paid (Pro on its way, or already on), or
/// cancelled (nothing taken).
class _Returned extends StatelessWidget {
  const _Returned({required this.paid, required this.active});

  final bool paid;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = !paid
        ? context.tr('Paiement annulé : rien n\'a été prélevé.')
        : active
            ? context.tr('Merci ! Marakaj Pro est actif.')
            : context.tr('Merci ! Paiement reçu — Marakaj Pro s\'active dans quelques secondes.');
    return Container(
      key: const Key('stripe-returned'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: paid ? kInk : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(paid ? Icons.check_circle_outline : Icons.info_outline,
              color: paid ? kPaper : kInk),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: paid ? kPaper : kInk)),
          ),
          if (paid && !active)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: kPaper),
            ),
        ],
      ),
    );
  }
}

/// « Ou gagnez-le » (085): everything for 30 days, for cauris earned by
/// doing well. « Ou » only where Pro is also sold ([sells]); the iPhone
/// app offers nothing to choose it against (125).
class _EarnIt extends StatelessWidget {
  const _EarnIt({required this.org, required this.cost, required this.sells});

  final OrgSummary org;
  final int cost;
  final bool sells;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: const Key('earn-pro'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: maraDeep,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const CauriIcon(size: 26),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                    context.tr(sells ? 'Ou gagnez Marakaj Pro' : 'Gagnez Marakaj Pro'),
                    style: theme.textTheme.titleMedium?.copyWith(
                        color: maraPaper, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            context.tr('Vos commandes, vos clients fidèles et votre vitrine rapportent des cauris. Avec {cost} cauris, tout Marakaj Pro est à vous pour 30 jours — ou débloquez un seul outil pour moins.', {'cost': cost}),
            style: theme.textTheme.bodyMedium?.copyWith(color: maraPaper),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () => UnlockSheet.open(context, org: org, feature: 'pro_all'),
            style: FilledButton.styleFrom(
                backgroundColor: maraCaramel, foregroundColor: maraDeep),
            icon: const CauriIcon(size: 16, color: maraDeep),
            label: Text(context.tr('Débloquer avec {cost} cauris', {'cost': cost})),
          ),
        ],
      ),
    );
  }
}

/// The columns' heads: Kaj and Kaj Pro, Pro's price under its name.
class _Header extends StatelessWidget {
  const _Header({this.proPrice});

  final String? proPrice;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        const Expanded(flex: 5, child: SizedBox()),
        Expanded(
          flex: 2,
          child: Column(
            children: [
              Text(context.tr('Marakaj'), style: theme.textTheme.titleSmall),
              Text(context.tr('Gratuit'), style: theme.textTheme.bodySmall?.copyWith(color: kMist)),
            ],
          ),
        ),
        Expanded(
          flex: 3,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
            decoration: BoxDecoration(
              color: kInk,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              children: [
                Text(context.tr('Marakaj Pro'),
                    style: theme.textTheme.titleSmall?.copyWith(color: kPaper)),
                if (proPrice != null)
                  Text(proPrice!,
                      key: const Key('pro-price'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(color: kPaper)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.row});

  final PlanRow row;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget cell(Object? v, {required bool pro}) {
      if (v is CaurisPrice) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lock_outline, size: 14, color: kMist),
            const SizedBox(width: 3),
            CaurisAmount(v.cost,
                iconSize: 13,
                style: theme.textTheme.bodySmall?.copyWith(color: kMist)),
          ],
        );
      }
      if (v == true) {
        return Icon(Icons.check, size: 20, color: pro ? kInk : kMist);
      }
      if (v == null) return const Text('—', style: TextStyle(color: kMist));
      return Text(v is String ? context.tr(v) : '$v',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: pro ? FontWeight.w700 : FontWeight.w400,
            color: pro ? kInk : kMist,
          ));
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Expanded(flex: 5, child: Text(context.tr(row.label), style: theme.textTheme.bodyMedium)),
          Expanded(flex: 2, child: Center(child: cell(row.free, pro: false))),
          Expanded(flex: 3, child: Center(child: cell(row.pro, pro: true))),
        ],
      ),
    );
  }
}

/// The whole comparison, from the platform's terms — public so a test can
/// read it without drawing the page.
class ProPlansScreenRows {
  /// An Événementiel's (182): everything to make and send a card free; the
  /// Premium designs, the guests' album and tickets past the free ones, Pro.
  static List<(String, List<PlanRow>)> events(EventsPlanNumbers n) => [
        (
          'Pour tous',
          const [
            PlanRow('Cartes d\'invitation classiques et animées', true, true),
            PlanRow('Studio : composez votre carte au doigt', true, true),
            PlanRow('Réponses des invités et carte d\'invité avec QR code', true, true),
            PlanRow('Lien à partager, aperçu WhatsApp', true, true),
            PlanRow('PDF à imprimer', true, true),
          ],
        ),
        (
          'Avec Marakaj Pro',
          const [
            PlanRow('Modèles et décors animés Premium', null, true),
            PlanRow('Album photo des invités', null, true),
            PlanRow('Album réservé aux invités, photos validées avant d\'être vues', null, true),
          ],
        ),
        (
          'Sans limite',
          [
            PlanRow('Billets vendus par carte', '${n.freeTickets}', 'Illimité'),
            PlanRow('Textes de l\'assistant par jour', n.assistFreeDay == 0 ? null : '${n.assistFreeDay}', '40'),
          ],
        ),
      ];

  /// A shop's, a farm's or an association's ([profile]; a legacy church
  /// reads as an association): its own free tools, and only the Pro ones
  /// that mean something to it ([PlanTerms.fits]: an association has no
  /// delivery).
  static List<(String, List<PlanRow>)> of(PlanTerms t,
          {Map<String, int> costs = const {}, String profile = 'retail'}) =>
      [
        ('Pour tous', freeFor(profile)),
        (
          'Avec Marakaj Pro',
          [
            for (final f in t.proFeatures)
              if (PlanTerms.fits(f, profile))
                PlanRow(PlanTerms.labelOf(f),
                    costs[f] == null ? null : CaurisPrice(costs[f]!), true),
          ],
        ),
        (
          'Sans limite',
          [
            PlanRow('Comptes de l\'équipe', '${t.freeMaxStaff}', 'Illimité'),
            PlanRow('Factures par mois', '${t.freeMaxInvoicesMonth}', 'Illimité'),
            PlanRow('Articles en photo', '${t.freePhotoItems}', 'Illimité'),
            PlanRow('Historique', translate(trCurrent, '{n} mois', {'n': t.freeHistoryMonths}), 'Complet'),
          ],
        ),
      ];

  /// What a business of [profile] has without Pro. It was the shop's list
  /// for every kind: an association read « Caisse, articles et stock » and
  /// « Logo de la boutique », a farm nothing of its animals.
  static List<PlanRow> freeFor(String profile) => switch (profile) {
        'farm' => const [
            PlanRow('Animaux, bandes et cultures', true, true),
            PlanRow('Stock, ventes et produits à vendre', true, true),
            PlanRow('Carnet de crédit et reçus', true, true),
            PlanRow('Vitrine en ligne et commandes à retirer', true, true),
            PlanRow('Logo de la ferme', true, true),
            PlanRow('Alertes de nouvelles commandes', true, true),
          ],
        'association' || 'church' => const [
            PlanRow('Membres et cotisations', true, true),
            PlanRow('Recettes, dépenses et clôture de la journée', true, true),
            PlanRow('Rapports et relevés de dons', true, true),
            PlanRow('Vitrine en ligne : services et demandes', true, true),
            PlanRow('Logo de l\'association', true, true),
            PlanRow('Alertes de nouvelles demandes', true, true),
          ],
        _ => const [
            PlanRow('Caisse, articles et stock', true, true),
            PlanRow('Carnet de crédit et reçus', true, true),
            PlanRow('Vitrine en ligne et commandes à retirer', true, true),
            PlanRow('Logo de la boutique', true, true),
            PlanRow('Alertes de nouvelles commandes', true, true),
          ],
      };
}

