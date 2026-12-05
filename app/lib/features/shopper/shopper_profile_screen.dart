import 'dart:async';
import 'dart:convert';
import '../help/trainer_inbox_tile.dart';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/auth/whatsapp_phone.dart';
import '../../core/errors.dart';
import '../../core/l10n/tr.dart';
import '../../core/nav/app_scope.dart';
import '../../core/nav/router.dart';
import '../../core/onboarding/business_creation.dart' show suggestedTowns, townCountry;
import '../../core/shopper/shopper_repository.dart';
import '../../core/site/site.dart';
import '../../core/storefront/hidden_vitrines.dart';
import '../../core/storefront/storefront_repository.dart' show whatsappShareUrl;
import '../../core/theme/mara_mark.dart';
import '../../l10n/strings.dart';
import '../../core/admin/admin_repository.dart' show AccountRefused;
import '../account/account_deletion.dart' show accountRefusalText;
import '../account/support.dart';
import '../storefront/shop_style.dart';
import '../storefront/whatsapp_verify_screen.dart';
import 'report_sheet.dart';
import '../../core/notify/notifications_repository.dart';
import '../notify/notification_settings_sheet.dart';
import '../notify/notifications_screen.dart' show NotificationBell;
import '../notify/push_offer.dart';

/// « Mon compte » for somebody who shops (113): the approved proposal, in
/// the street's own look. Who they are (photo, name, WhatsApp number, city);
/// what they bought (orders, bookings, the vitrines they follow, where they
/// are delivered); how they like to pay — cash, and Wave only when the
/// platform allows it (RULE M); the settings that already exist, linked;
/// the two ways to do more on Mara (courier, own business); a friend; help;
/// their data. A business's people keep their Compte; it links here for
/// « Mes achats ».
class ShopperProfileScreen extends StatefulWidget {
  const ShopperProfileScreen({super.key, required this.shopper, this.whatsApp});

  final ShopperRepository shopper;

  /// The WhatsApp proof (109); null: Supabase's, through the scope.
  final WhatsAppPhone? whatsApp;

  @override
  State<ShopperProfileScreen> createState() => _ShopperProfileScreenState();
}

class _ShopperProfileScreenState extends State<ShopperProfileScreen> {
  ShopperProfile? _profile;
  String? _error;
  bool _busy = false;

  /// How many vitrines this device hid (150).
  int _hidden = 0;

  Future<void> _readHidden() async {
    final db = AppScope.read(context)?.db;
    if (db == null) return;
    final n = (await HiddenVitrines(db).list()).length;
    if (mounted && n != _hidden) setState(() => _hidden = n);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    unawaited(_readHidden());
    if (!widget.shopper.isConfigured) {
      setState(() => _error = context.tr('Votre compte a besoin d\'une connexion.'));
      return;
    }
    try {
      final p = await widget.shopper.profile();
      if (mounted) {
        setState(() {
          _profile = p;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = context.tr('Votre compte n\'a pas pu être chargé. Vérifiez le réseau.'));
      }
    }
  }

  void _say(String text) => ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _save({String? city, String? payment}) async {
    setState(() => _busy = true);
    try {
      await widget.shopper.setSettings(city: city, payment: payment);
      await _load();
    } catch (e) {
      _say(describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editCity() async {
    final city = await showDialog<String>(
      context: context,
      builder: (_) => _CityDialog(current: _profile?.city),
    );
    if (city != null && mounted) await _save(city: city);
  }

  Future<void> _verify() async {
    final phone = widget.whatsApp ??
        SupabaseWhatsAppPhone(AppScope.read(context)?.auth.client);
    final proved = await Navigator.of(context).push(WhatsAppVerifyScreen.route(phone));
    if (proved != null && mounted) {
      _say(context.tr('Numéro WhatsApp vérifié.'));
      await _load();
    }
  }

  Future<void> _open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && mounted) _say(context.tr('Impossible d\'ouvrir WhatsApp sur cet appareil.'));
    } catch (_) {
      if (mounted) _say(context.tr('Impossible d\'ouvrir WhatsApp sur cet appareil.'));
    }
  }

  /// « Parrainer un ami »: shoppers have no referral code (a code names a
  /// business, 084), so the street's own address travels, on WhatsApp.
  void _invite() => _open(whatsappShareUrl(context.tr(
      'Je fais mes achats sur Marakaj : les vitrines des boutiques, des fermes et des associations de chez nous. {url}',
      {'url': siteOrigin})));

  Future<void> _download() async {
    setState(() => _busy = true);
    try {
      final text = await widget.shopper.exportData();
      await SharePlus.instance.share(ShareParams(
        files: [
          XFile.fromData(
            utf8.encode(text),
            mimeType: 'application/json',
            name: 'mes-donnees-marakaj.json',
          ),
        ],
        fileNameOverrides: const ['mes-donnees-marakaj.json'],
      ));
    } catch (e) {
      if (mounted) _say(context.tr('Téléchargement impossible : {error}', {'error': describeError(e)}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final scope = AppScope.of(context);
    // The website's Apple popup, ready before the confirmation (139).
    scope.auth.warmAppleWeb();
    final gone = await showDialog<bool>(
      context: context,
      builder: (_) => DeleteAccountDialog(
        delete: () async {
          if (!scope.admin.canManageAccounts) {
            throw StateError(
                'La suppression en ligne n\'est pas encore ouverte : écrivez à Marakaj et votre compte sera supprimé.');
          }
          // An Apple account, on the iPhone: Apple's sheet once more, for
          // the code that revokes Apple's token (130); on the website,
          // Apple's popup (139).
          final code = await scope.auth.appleReauthorizationCode();
          await scope.admin.deleteMyAccount(
              appleAuthorizationCode: code, appleClient: scope.auth.appleCodeClient);
        },
        reauth: scope.session.signOut,
      ),
    );
    if (gone == true && mounted) {
      _say(context.tr('Votre compte est supprimé. Au revoir !'));
      await scope.session.signOut();
    }
  }

  Future<void> _signOut() async {
    final session = AppScope.of(context).session;
    await session.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final p = _profile;
    return ShopPage(
      title: context.tr('Mon profil'),
      leading: IconButton(
        tooltip: context.tr('Les vitrines'),
        icon: const Icon(Icons.arrow_back),
        onPressed: () => context.canPop() ? context.pop() : context.go(Routes.directory),
      ),
      // The shopper's bell (115): their orders, bookings, followed vitrines.
      trailing: NotificationBell(
        notify: AppScope.of(context).notify,
        scope: NotifyScope.customer,
        listRoute: Routes.myNotifications,
      ),
      body: p == null
          ? (_error == null
              ? const Center(child: CircularProgressIndicator())
              : ShopNotice(
                  text: _error!,
                  action: OutlinedButton(onPressed: _load, child: Text(context.tr('Réessayer'))),
                ))
          : RefreshIndicator(
              onRefresh: _load,
              child: ShopScroll(
                footer: ShopWidth(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: const ShopFooter(),
                  ),
                ),
                children: [
                  ShopWidth(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: _sections(context, p),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  List<Widget> _sections(BuildContext context, ShopperProfile p) {
    final scope = AppScope.of(context);
    final english = scope.localeController.effective.languageCode == 'en';
    final courier = p.courier != null;
    return [
      const SizedBox(height: 20),
      _Header(
        profile: p,
        picture: widget.shopper.picture,
        onName: () => context.push(Routes.myProfile),
        onVerify: p.verifiedPhone == null && p.verifyOn ? _verify : null,
        onCity: _busy ? null : _editCity,
      ),
      // The ring with the app closed (115), until this device rings; its
      // space only when it is drawn.
      PushOfferCard(
        notify: scope.notify,
        padding: const EdgeInsets.only(top: 16),
        message: context.tr('Soyez prévenu quand votre commande avance, même l\'application fermée.'),
      ),
      _Section(context.tr('Mes achats'), [
        _Row(
          key: const Key('shopper-orders'),
          icon: Icons.receipt_long_outlined,
          title: context.tr('Mes commandes'),
          subtitle: p.ordersOpen > 0
              ? context.tr('{n} en cours', {'n': p.ordersOpen})
              : context.tr('En cours et passées, avec « Recommander »'),
          onTap: () => context.push(Routes.myOrders),
        ),
        _Row(
          key: const Key('shopper-bookings'),
          icon: Icons.event_available_outlined,
          title: context.tr('Mes réservations'),
          subtitle: context.tr('Les services réservés sur rendez-vous'),
          onTap: () => context.push(Routes.bookings),
        ),
        // « Mes billets » and « Mes invitations » (183): the tickets, and the cards confirmed with their photos
        _Row(
          key: const Key('shopper-tickets'),
          icon: Icons.confirmation_number_outlined,
          title: context.tr('Mes billets'),
          subtitle: context.tr('Vos billets et leurs QR codes, même sans connexion'),
          onTap: () => context.push(Routes.myTickets),
        ),
        _Row(
          key: const Key('shopper-invitations'),
          icon: Icons.celebration_outlined,
          title: context.tr('Mes invitations'),
          subtitle: context.tr('Les cartes où vous avez confirmé votre présence, et vos photos'),
          onTap: () => context.push(Routes.myInvitations),
        ),
        _Row(
          key: const Key('shopper-favourites'),
          icon: Icons.favorite_border,
          title: context.tr('Mes vitrines favorites'),
          subtitle: p.follows == 0
              ? context.tr('Touchez ♥ sur une vitrine pour la suivre')
              : p.follows == 1
                  ? context.tr('1 suivie')
                  : context.tr('{n} suivies', {'n': p.follows}),
          onTap: () async {
            await context.push(Routes.favourites);
            if (mounted) await _load();
          },
        ),
        // « Vitrines masquées » (150): hidden on this device, shown again here.
        _Row(
          key: const Key('shopper-hidden'),
          icon: Icons.visibility_off_outlined,
          title: context.tr('Vitrines masquées'),
          subtitle: _hidden == 0
              ? context.tr('Aucune : « Masquer » est dans le menu ⋮ d\'une vitrine')
              : _hidden == 1
              ? context.tr('1 vitrine masquée sur ce téléphone')
              : context.tr('{n} vitrines masquées sur ce téléphone', {'n': _hidden}),
          onTap: () async {
            await context.push(Routes.hiddenVitrines);
            if (mounted) await _readHidden();
          },
        ),
        _Row(
          key: const Key('shopper-addresses'),
          icon: Icons.home_work_outlined,
          title: context.tr('Mes adresses de livraison'),
          subtitle: p.addresses.isEmpty
              ? context.tr('Maison, travail : choisies à la commande')
              : p.addresses.map((a) => addressName(context, a)).join(' · '),
          onTap: () async {
            await context.push(Routes.addresses);
            if (mounted) await _load();
          },
        ),
      ]),
      _Section(context.tr('Paiement préféré'), [
        _PaymentChoice(
          profile: p,
          busy: _busy,
          onChanged: (v) => _save(payment: v),
        ),
      ]),
      _Section(context.tr('Réglages'), [
        _Row(
          key: const Key('shopper-notifications'),
          icon: Icons.notifications_outlined,
          title: context.tr('Notifications'),
          subtitle: context.tr('Vos commandes et les nouveautés de vos vitrines'),
          onTap: () => context.push(Routes.myNotifications),
        ),
        // The switches per type, this device's ring and the test (115).
        _Row(
          key: const Key('shopper-notification-settings'),
          icon: Icons.tune,
          title: context.tr('Réglages des notifications'),
          subtitle: context.tr('Ce qui sonne, et une notification test'),
          onTap: () => NotificationSettingsSheet.open(context,
              notify: scope.notify, audiences: {'customer', if (courier) 'courier'}),
        ),
        _Row(
          key: const Key('shopper-language'),
          icon: Icons.translate,
          title: Strings.of(context).language,
          subtitle: english ? 'English' : 'Français',
          onTap: () => context.push(Routes.language),
        ),
      ]),
      _Section(context.tr('Avec Marakaj'), [
        _Row(
          key: const Key('shopper-courier'),
          icon: Icons.sports_motorsports_outlined,
          title: courier ? context.tr('Espace livreur') : context.tr('Devenir livreur'),
          subtitle: courier
              ? context.tr('Vos courses et vos gains')
              : context.tr('Livrez les commandes de votre quartier'),
          onTap: () => context.push(courier ? Routes.courier : Routes.becomeCourier),
        ),
        if (!p.member)
          _Row(
            key: const Key('shopper-create'),
            icon: Icons.add_business_outlined,
            title: context.tr('Créer mon activité'),
            subtitle: context.tr('Une boutique, une ferme ou une association'),
            onTap: () => context.push(Routes.createBusiness),
          ),
        _Row(
          key: const Key('shopper-invite'),
          icon: Icons.share_outlined,
          title: context.tr('Parrainer un ami'),
          subtitle: context.tr('Envoyez-lui Marakaj sur WhatsApp'),
          onTap: _invite,
        ),
      ]),
      _Section(context.tr('Aide'), [
        // « Aide Mara » (126): the same card as a business's Compte.
        const SupportCard(framed: false),
        // 136: a trainer with no business of their own reaches the inbox
        // here (and from the bell).
        TrainerInboxTile(
          builder: (waiting) => _Row(
            key: const Key('shopper-trainer-inbox'),
            icon: Icons.support_agent_outlined,
            title: context.tr('Demandes reçues · formateurs'),
            subtitle: waiting > 0
                ? context.tr('{n} en attente', {'n': waiting})
                : context.tr('Ce que les entreprises demandent aux formateurs'),
            onTap: () => context.push(Routes.trainerInbox),
          ),
        ),
        _Row(
          key: const Key('shopper-report'),
          icon: Icons.flag_outlined,
          title: context.tr('Signaler un problème'),
          subtitle: context.tr('Une commande, une vitrine, l\'application'),
          onTap: () => showReportSheet(context, shopper: widget.shopper),
        ),
        _Row(
          icon: Icons.help_outline,
          title: context.tr('Questions fréquentes'),
          onTap: () => context.push(Routes.faq),
        ),
      ]),
      _Section(context.tr('Mes données'), [
        _Row(
          key: const Key('shopper-download'),
          icon: Icons.download_outlined,
          title: context.tr('Télécharger mes données'),
          subtitle: context.tr('Profil, commandes, adresses, favoris'),
          onTap: _busy ? null : _download,
        ),
        _Row(
          key: const Key('shopper-delete'),
          icon: Icons.delete_outline,
          title: context.tr('Supprimer mon compte'),
          danger: true,
          onTap: _delete,
        ),
        _Row(
          icon: Icons.privacy_tip_outlined,
          title: context.tr('Politique de confidentialité'),
          onTap: () => context.push(Routes.privacy),
        ),
        _Row(
          icon: Icons.description_outlined,
          title: context.tr('Conditions d\'utilisation'),
          onTap: () => context.push(Routes.terms),
        ),
      ]),
      const SizedBox(height: 28),
      OutlinedButton.icon(
        key: const Key('shopper-sign-out'),
        onPressed: _signOut,
        icon: const Icon(Icons.logout),
        label: Text(context.tr('Se déconnecter')),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          foregroundColor: ShopStyle.ink,
        ),
      ),
    ];
  }
}

/// « Maison », « Travail », or the other place's own name.
String addressName(BuildContext context, SavedAddress a) => switch (a.kind) {
      'home' => context.tr('Maison'),
      'work' => context.tr('Travail'),
      _ => a.label ?? context.tr('Autre'),
    };

/// Who is holding the phone: the photo (Google's, or the initial), the
/// name and the way to change it, the WhatsApp number — proved, or the
/// way to prove it — and the city.
class _Header extends StatelessWidget {
  const _Header({
    required this.profile,
    required this.picture,
    required this.onName,
    required this.onVerify,
    required this.onCity,
  });

  final ShopperProfile profile;
  final String? picture;
  final VoidCallback onName;
  final VoidCallback? onVerify;
  final VoidCallback? onCity;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final name = p.name ?? context.tr('Mon profil');
    final initial = name.characters.isEmpty ? '?' : name.characters.first.toUpperCase();
    final proved = p.verifiedPhone;
    return Material(
      color: ShopStyle.stone,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 12, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            key: const Key('shopper-name'),
            onTap: onName,
            borderRadius: BorderRadius.circular(12),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 32,
                  backgroundColor: maraDeep,
                  foregroundImage: picture == null ? null : NetworkImage(picture!),
                  onForegroundImageError: picture == null ? null : (_, _) {},
                  child: Text(initial,
                      style: const TextStyle(
                          fontSize: 26, fontWeight: FontWeight.w700, color: maraCaramel)),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 21, fontWeight: FontWeight.w700, color: ShopStyle.ink)),
                      const SizedBox(height: 2),
                      Text(context.tr('Mes informations'),
                          style: const TextStyle(
                              fontSize: 14,
                              color: ShopStyle.mist,
                              decoration: TextDecoration.underline)),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: ShopStyle.mist),
              ],
            ),
          ),
          const SizedBox(height: 14),
          // The number: proved on WhatsApp, or the way to prove it.
          Row(
            key: const Key('shopper-phone'),
            children: [
              Icon(proved != null ? Icons.verified : Icons.chat_outlined,
                  size: 20, color: proved != null ? maraGreen : ShopStyle.mist),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  proved != null
                      ? context.tr('{phone} · WhatsApp vérifié', {'phone': proved})
                      : (p.phone ?? context.tr('Pas encore de numéro')),
                  style: const TextStyle(fontSize: 15, color: ShopStyle.ink),
                ),
              ),
              if (onVerify != null)
                TextButton(
                  key: const Key('shopper-verify'),
                  onPressed: onVerify,
                  child: Text(context.tr('Vérifier')),
                ),
            ],
          ),
          const SizedBox(height: 4),
          InkWell(
            key: const Key('shopper-city'),
            onTap: onCity,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  const Icon(Icons.location_city_outlined, size: 20, color: ShopStyle.mist),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      p.city ?? context.tr('Ajouter ma ville'),
                      style: TextStyle(
                        fontSize: 15,
                        color: p.city == null ? ShopStyle.mist : ShopStyle.ink,
                        decoration: p.city == null ? TextDecoration.underline : null,
                      ),
                    ),
                  ),
                  const Icon(Icons.edit_outlined, size: 18, color: ShopStyle.mist),
                ],
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }
}

/// A heading and its rows, on a stone card with hairlines between.
class _Section extends StatelessWidget {
  const _Section(this.title, this.children);

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
            child: ShopSectionLabel(title),
          ),
          Material(
            color: ShopStyle.paper,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              side: const BorderSide(color: ShopStyle.line),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0) const Divider(height: 1, indent: 56),
                  children[i],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final color = danger ? Theme.of(context).colorScheme.error : ShopStyle.ink;
    return ListTile(
      minTileHeight: 60,
      leading: Icon(icon, color: color),
      title: Text(title,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: color)),
      subtitle: subtitle == null
          ? null
          : Text(subtitle!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13.5, color: ShopStyle.mist)),
      trailing: const Icon(Icons.chevron_right, size: 20, color: ShopStyle.mist),
      onTap: onTap,
    );
  }
}

/// Cash; Wave beside it only while the platform allows it (RULE M) — not
/// greyed, not drawn.
class _PaymentChoice extends StatelessWidget {
  const _PaymentChoice({required this.profile, required this.busy, required this.onChanged});

  final ShopperProfile profile;
  final bool busy;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    if (!profile.waveAllowed) {
      return ListTile(
        key: const Key('shopper-payment-cash'),
        minTileHeight: 60,
        leading: const Icon(Icons.payments_outlined, color: ShopStyle.ink),
        title: Text(context.tr('Espèces'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: ShopStyle.ink)),
        subtitle: Text(context.tr('Vous payez au retrait ou à la livraison.'),
            style: const TextStyle(fontSize: 13.5, color: ShopStyle.mist)),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<String>(
            key: const Key('shopper-payment'),
            segments: [
              ButtonSegment(
                value: 'cash',
                label: Text(context.tr('Espèces')),
                icon: const Icon(Icons.payments_outlined),
              ),
              ButtonSegment(
                value: 'wave',
                label: Text(context.tr('Wave')),
                icon: const Icon(Icons.phone_iphone_outlined),
              ),
            ],
            selected: {profile.payment},
            onSelectionChanged: busy ? null : (s) => onChanged(s.first),
          ),
          const SizedBox(height: 8),
          Text(context.tr('Choisi d\'avance à la commande, quand la vitrine le propose.'),
              style: const TextStyle(fontSize: 13, color: ShopStyle.mist)),
        ],
      ),
    );
  }
}

/// The city, typed or picked.
class _CityDialog extends StatefulWidget {
  const _CityDialog({this.current});

  final String? current;

  @override
  State<_CityDialog> createState() => _CityDialogState();
}

class _CityDialogState extends State<_CityDialog> {
  late final _text = TextEditingController(text: widget.current ?? '');

  /// The person's country first, then the world's big cities (122).
  late final _cities = suggestedTowns(
      townCountry(AppScope.read(context)?.session.identity?.phone));

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      // The keyboard up on a small phone: the dialog scrolls (A6).
      scrollable: true,
      title: Text(context.tr('Ma ville')),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const Key('city-field'),
              controller: _text,
              autofocus: true,
              maxLength: 60,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                  hintText: context.tr('Ex. : Ouagadougou, Paris, Montréal')),
              onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final c in _cities)
                  ActionChip(label: Text(c), onPressed: () => Navigator.of(context).pop(c)),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('Annuler')),
        ),
        FilledButton(
          key: const Key('city-save'),
          onPressed: () => Navigator.of(context).pop(_text.text.trim()),
          child: Text(context.tr('Enregistrer')),
        ),
      ],
    );
  }
}

/// « Supprimer mon compte »: said plainly, confirmed by typing a word.
/// Also the business Compte's (130: [message] and [details] say which
/// businesses go with the account).
class DeleteAccountDialog extends StatefulWidget {
  const DeleteAccountDialog({
    super.key,
    required this.delete,
    this.message,
    this.details,
    this.confirmLabel,
    this.reauth,
  });

  final Future<void> Function() delete;

  /// The server asks for a fresh sign-in (review S8): « Me reconnecter »
  /// signs the person out, to sign in again and come back.
  final Future<void> Function()? reauth;

  /// What happens, in place of the shopper's sentence.
  final String? message;

  /// Drawn under [message]: what disappears, business by business.
  final Widget? details;

  /// The red button, in place of « Supprimer ».
  final String? confirmLabel;

  @override
  State<DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<DeleteAccountDialog> {
  final _typed = TextEditingController();
  bool _busy = false;
  String? _error;
  bool _reauth = false;

  /// The word to type, in the reader's language.
  String _word(BuildContext context) => context.tr('SUPPRIMER');

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _error = null;
      _reauth = false;
    });
    try {
      await widget.delete();
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _reauth = e is AccountRefused && e.code == 'reauth';
          _error = e is AccountRefused
              ? accountRefusalText(context, e)
              : e is StateError
                  ? context.tr(e.message)
                  : describeError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final word = _word(context);
    final ready = _typed.text.trim().toUpperCase() == word && !_busy;
    final error = Theme.of(context).colorScheme.error;
    return AlertDialog(
      // The keyboard up on a small phone: the dialog scrolls (A6).
      scrollable: true,
      icon: Icon(Icons.delete_forever_outlined, color: error),
      title: Text(context.tr('Supprimer mon compte ?')),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.message ?? context.tr('Votre compte, vos adresses et vos favoris seront effacés pour toujours. Vos commandes restent chez les boutiques, sans votre nom ni votre numéro.')),
            ?widget.details,
            const SizedBox(height: 14),
            Text(context.tr('Pour confirmer, tapez {word} :', {'word': word}),
                style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            TextField(
              key: const Key('delete-word'),
              controller: _typed,
              enabled: !_busy,
              textCapitalization: TextCapitalization.characters,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(hintText: word),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, key: const Key('delete-error'), style: TextStyle(color: error)),
            ],
            if (_reauth && widget.reauth != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('delete-reauth'),
                icon: const Icon(Icons.login),
                label: Text(context.tr('Me reconnecter')),
                onPressed: () async {
                  Navigator.of(context).pop(false);
                  await widget.reauth!();
                },
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(context.tr('Garder mon compte')),
        ),
        FilledButton(
          key: const Key('delete-confirm'),
          style: FilledButton.styleFrom(backgroundColor: error),
          onPressed: ready ? _go : null,
          child: _busy
              ? const SizedBox(
                  width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(widget.confirmLabel ?? context.tr('Supprimer')),
        ),
      ],
    );
  }
}
