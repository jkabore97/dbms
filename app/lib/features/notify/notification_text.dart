import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import '../../core/access/plan_terms.dart';
import '../../core/access/store_rules.dart' show sellsDigitalInApp;
import '../../core/format/money.dart';
import '../../core/l10n/tr.dart';
import '../../core/nav/router.dart';
import '../../core/orders/booking.dart';
import '../../core/notify/notifications_repository.dart';
import '../courier/courier_words.dart' show courierReasonLabel;
import '../help/help_words.dart' show helpSubjectLabel;

/// What a ring of the bell says, and where a tap on it goes.
///
/// The server writes each row's `message` in French — the push (060) sends
/// it as it is — and, since 099, the event's facts beside it in `params`.
/// On a French phone the server's line is shown, word for word what the
/// push said. On an English phone the line is written here from the kind
/// and its facts. A row with no facts (written before 099, or a message the
/// platform typed) reads as the server wrote it.
/// The bells that carry an amount (144): written from their facts in
/// every language.
const _moneyKinds = {
  'new_order', 'delivery_available', 'courier_cash_received', 'order_paid',
  'debt_settled', 'vitrine_news',
};

String notificationLine(BuildContext context, NotificationRow n) {
  final p = n.params;
  // 144: a line with an amount is written here in French too, from its
  // facts — the server's own words for an older row said « 12,000.00 XOF »
  // or « 1500 F » whatever the money; the app writes it as every screen
  // does (« 12 000 FCFA », « 12,50 EUR »).
  if (p.isEmpty || (context.trLanguage != 'en' && !_moneyKinds.contains(n.kind))) return n.message;
  String s(String key) => '${p[key] ?? ''}';
  bool yes(String key) => p[key] == true;
  num? number(String key) {
    final v = p[key];
    return v is num ? v : num.tryParse('${v ?? ''}');
  }

  String money(String key, [String? currency]) {
    final v = number(key);
    final c = currency ?? (s('currency').isEmpty ? 'XOF' : s('currency'));
    return v == null ? '' : moneyFormat(c).format(v);
  }

  String date(String key) {
    final d = DateTime.tryParse(s(key));
    return d == null ? '' : DateFormat('dd/MM/yyyy', 'en').format(d);
  }

  final toShop = s('to') == 'shop';
  // A booking's slot (125), on Ouagadougou's clock.
  String when(String key) {
    final d = DateTime.tryParse(s(key));
    return d == null ? '' : bookingWhen(d, context.trLanguage, short: true);
  }

  switch (n.kind) {
    // 136: « Besoin d'aide » — the trainers', the business's, the platform's.
    case 'help_request':
      return context.tr('Demande d\'aide — {org} : {subject}',
          {'org': s('org'), 'subject': helpSubjectLabel(context, s('subject'))});
    case 'help_escalated':
      return context.tr('Demande d\'aide sans réponse — {org} : {subject}',
          {'org': s('org'), 'subject': helpSubjectLabel(context, s('subject'))});
    case 'help_taken':
      return context.tr('{who} (formation Marakaj) s\'occupe de votre demande d\'aide.', {'who': s('who')});
    case 'help_visit':
      return s('visit_answer') == 'accepted'
          ? context.tr('{who} viendra vous voir.', {'who': s('who')})
          : context.tr('{who} vous propose plutôt un appel.', {'who': s('who')});
    case 'help_resolved':
      return context.tr('{who} a marqué votre demande résolue. C\'est réglé ?', {'who': s('who')});
    case 'help_reopened':
      return context.tr('{org} : « pas encore réglé » — la demande vous revient.', {'org': s('org')});
    case 'help_access':
      return context.tr('{org} vous ouvre son activité en lecture seule pour 48 h.', {'org': s('org')});
    case 'help_access_ended':
      return context.tr('{org} a retiré votre accès en lecture seule.', {'org': s('org')});
    case 'help_closed':
      return context.tr('{org} a fermé la demande', {'org': s('org')});
    case 'low_stock':
      return context.tr('Stock bas : {name} ({n} restant)',
          {'name': s('name'), 'n': s('quantity')});
    case 'member_joined':
      return context.tr('{who} a rejoint {org}', {'who': s('who'), 'org': s('org')});
    case 'debt_settled':
      return context.tr('Crédit soldé : {name} a fini de payer {amount}',
          {'name': s('customer'), 'amount': money('amount')});
    case 'tontine_ready':
      return context.tr('Tontine {name} : tour {round} prêt à clore, tout le monde a payé',
          {'name': s('name'), 'round': s('round')});
    case 'new_order':
      final total = [
        money('total'),
        if (yes('wave')) ' (Wave)',
        if (number('fee') != null)
          context.tr(' + livraison {fee}', {'fee': money('fee')}),
      ].join();
      // 125: a booking says its day and time.
      if (yes('booking') && s('at').isNotEmpty) {
        return context.tr('Rendez-vous demandé par {name} — {when} : {total}',
            {'name': s('name'), 'when': when('at'), 'total': total});
      }
      return yes('booking')
          ? context.tr('Nouvelle demande de {name} : {total}', {'name': s('name'), 'total': total})
          : context.tr('Nouvelle commande de {name} : {total}', {'name': s('name'), 'total': total});
    case 'order_withdrawn':
      return yes('booking')
          ? context.tr('{name} a annulé sa demande', {'name': s('name')})
          : context.tr('{name} a annulé sa commande', {'name': s('name')});
    case 'order_accepted' || 'order_ready' || 'order_picked_up' || 'order_refused' ||
          'order_cancelled' when s('to') == 'customer':
      final status = switch (s('status')) {
        'accepted' => context.tr('acceptée'),
        'ready' => context.tr('prête'),
        'picked_up' => yes('booking') ? context.tr('terminée') : context.tr('récupérée'),
        'refused' => context.tr('refusée'),
        _ => context.tr('annulée'),
      };
      final line = yes('booking')
          ? context.tr('Votre réservation chez {shop} : {status}', {'shop': s('shop'), 'status': status})
          : context.tr('Votre commande chez {shop} : {status}', {'shop': s('shop'), 'status': status});
      // The shop's own words on a refusal (115), as it typed them.
      return s('reason').isEmpty ? line : '$line — ${s('reason')}';
    // 125: a booking's answers, each way.
    // 159: the day before a card's event, its admins.
    case 'event_tomorrow':
      // One guest, one person: in the singular (an English phone reads this
      // line; a French one, the server's own, 159).
      final day = {'title': s('title'), 'yes': s('yes'), 'people': s('people')};
      return switch ((s('yes') == '1', s('people') == '1')) {
        (true, true) => context.tr('Demain : « {title} » — 1 invité a dit oui (1 personne). Rappelez-le depuis Invités.', day),
        (true, false) => context.tr('Demain : « {title} » — 1 invité a dit oui ({people} personnes). Rappelez-le depuis Invités.', day),
        (false, true) => context.tr('Demain : « {title} » — {yes} invités ont dit oui (1 personne). Rappelez-les depuis Invités.', day),
        (false, false) => context.tr('Demain : « {title} » — {yes} invités ont dit oui ({people} personnes). Rappelez-les depuis Invités.', day),
      };
    // 183: « Confirmer ma présence » — the guest's bell, the organiser's.
    case 'event_presence_guest':
      return context.tr('Présence confirmée à « {title} » : vous pouvez ajouter vos photos.', {'title': s('title')});
    // 185: an event cancelled, its buyers' and its confirmed guests'
    case 'event_cancelled_buyer':
    case 'event_cancelled_guest':
      return s('reason').isEmpty
          ? context.tr('« {title} » est annulé.', {'title': s('title')})
          : context.tr('« {title} » est annulé ({reason}).', {'title': s('title'), 'reason': s('reason')});
    case 'event_presence':
      final n = number('people')?.toInt() ?? 1;
      return n > 1
          ? context.tr('{name} a confirmé sa présence ({n} personnes) — {title}', {'name': s('name'), 'n': n, 'title': s('title')})
          : context.tr('{name} a confirmé sa présence (1 personne) — {title}', {'name': s('name'), 'title': s('title')});
    case 'booking_confirmed':
      return context.tr('Votre rendez-vous chez {shop} est confirmé : {when}',
          {'shop': s('shop'), 'when': when('at')});
    case 'booking_declined':
      final line = context.tr('Votre demande de rendez-vous chez {shop} est refusée', {'shop': s('shop')});
      return s('reason').isEmpty ? line : '$line — ${s('reason')}';
    case 'booking_proposed':
      return context.tr('{shop} propose une autre heure pour votre rendez-vous : {when}. Acceptez-la dans Mes commandes.',
          {'shop': s('shop'), 'when': when('at')});
    case 'booking_accepted':
      return context.tr('{name} accepte le rendez-vous : {when}', {'name': s('name'), 'when': when('at')});
    // 134: the customer cancelled a requested or confirmed booking.
    case 'booking_cancelled':
      return context.tr('Rendez-vous annulé par le client — {when}', {'when': when('at')});
    case 'delivery_cancelled':
      return context.tr('La livraison pour {name} a été annulée par la boutique', {'name': s('name')});
    case 'courier_approved':
      return context.tr('Vous êtes livreur Marakaj : les livraisons vous attendent.');
    // The dossier (112): sent back with its reason, a new photo asked, and
    // the platform's own bell for a dossier sent.
    case 'courier_refused':
      final note = s('note');
      return context.tr('Votre demande de livreur est à corriger : {reason}.',
              {'reason': courierReasonLabel(context, s('reason')).toLowerCase()}) +
          (note.isEmpty ? '' : ' $note');
    case 'courier_photo':
      return s('reason') == 'new_selfie'
          ? context.tr('Marakaj demande une nouvelle photo de votre selfie.')
          : context.tr('Marakaj demande une nouvelle photo de votre pièce d\'identité.');
    case 'courier_application':
      return context.tr('Nouvelle demande de livreur : {name}', {'name': s('name')});
    // 129: a new account, for Mara's admins — how it signed up.
    case 'new_user':
      final how = switch (s('method')) {
        'google' => 'Google',
        'apple' => 'Apple',
        'email' => context.tr('e-mail'),
        'phone' => context.tr('téléphone'),
        final other => other,
      };
      return context.tr('Nouveau compte : {name} ({how})', {'name': s('name'), 'how': how});
    // 115: the dossier arrived; a delivery waits near the courier; a shop
    // named them its courier; the cash handed over; the 7-day nudge.
    case 'courier_received':
      return context.tr('Votre demande de livreur est bien arrivée : Marakaj l\'examine et vous répond ici.');
    case 'delivery_available':
      final fee = money('fee');
      return fee.isEmpty
          ? context.tr('Nouvelle livraison près de vous : {shop}', {'shop': s('shop')})
          : context.tr('Nouvelle livraison près de vous : {shop} ({fee})', {'shop': s('shop'), 'fee': fee});
    case 'courier_shop_added':
      return context.tr('{shop} vous a ajouté à ses livreurs : ses livraisons vous arrivent en premier.',
          {'shop': s('shop')});
    case 'courier_cash_received':
      return context.tr('{shop} confirme avoir reçu l\'argent de la livraison pour {name} : {amount}.',
          {'shop': s('shop'), 'name': s('name'), 'amount': money('amount')});
    case 'courier_idle':
      return context.tr('Cela fait 7 jours sans livraison : des courses vous attendent sur Marakaj.');
    // 115: the account's own.
    case 'phone_verified':
      return context.tr('Votre numéro {phone} est vérifié.', {'phone': s('phone')});
    case 'test_push':
      return context.tr('Marakaj : ceci est une notification test. Si elle s\'affiche sur votre téléphone, tout marche.');
    case 'courier_suspended':
      return context.tr('Votre accès livreur est suspendu.');
    case 'courier_pending':
      return context.tr('Votre inscription livreur est à l\'étude.');
    case 'delivery_taken':
      return context.tr('Un livreur prend la commande de {name}', {'name': s('name')});
    case 'order_courier':
      return context.tr('Un livreur s\'occupe de votre commande chez {shop}', {'shop': s('shop')});
    case 'delivery_code_blocked':
      return context.tr('Livraison de {name} : bloquée — appelez le livreur. Le code ne la fermera plus.',
          {'name': s('name')});
    case 'delivery_code_locked':
      return context.tr('Livraison de {name} : 5 codes faux, bloquée 15 min. Appelez le livreur ou le client.',
          {'name': s('name')});
    case 'order_delivered':
      return toShop
          ? context.tr('La commande de {name} est livrée', {'name': s('name')})
          : context.tr('Votre commande chez {shop} est livrée', {'shop': s('shop')});
    case 'order_in_transit':
      return yes('self')
          ? context.tr('{shop} vous livre lui-même : votre commande est en route', {'shop': s('shop')})
          : context.tr('Votre commande chez {shop} est en route', {'shop': s('shop')});
    case 'delivery_failed':
      final reason = switch (s('reason')) {
        'absent' => context.tr('client absent'),
        'refused' => context.tr('refusée par le client'),
        'unreachable' => context.tr('client injoignable'),
        _ => context.tr('autre raison'),
      };
      return toShop
          ? context.tr('Livraison de {name} échouée ({reason}) : le livreur rapporte la commande.',
              {'name': s('name'), 'reason': reason})
          : context.tr('La livraison de votre commande chez {shop} n\'a pas pu se faire ({reason}).',
              {'shop': s('shop'), 'reason': reason});
    case 'order_paid':
      if (toShop) {
        return context.tr('Commande payée par Wave : {amount}. L\'argent part sur votre numéro Wave.',
            {'amount': money('amount')});
      }
      return yes('wave')
          ? context.tr('Paiement reçu par {shop} : merci !', {'shop': s('shop')})
          : context.tr('Votre paiement chez {shop} est confirmé', {'shop': s('shop')});
    case 'spot_approved':
      // 139: paid in a store or by card, verified by the Worker. The
      // store's own name every build may say; « par carte » not in the
      // iPhone app (125).
      if (s('store') == 'google' || s('store') == 'apple' || s('store') == 'stripe') {
        final start = DateTime.tryParse(s('starts_at'))?.toLocal();
        final when = start == null ? '' : DateFormat('dd/MM, HH:mm', 'en').format(start);
        return switch (s('store')) {
          'google' => context.tr('Mise en avant payée sur Google Play : elle commence le {date}.', {'date': when}),
          'apple' => context.tr('Mise en avant payée sur l\'App Store : elle commence le {date}.', {'date': when}),
          _ => sellsDigitalInApp
              ? context.tr('Mise en avant payée par carte : elle commence le {date}.', {'date': when})
              : context.tr('Votre mise en avant est programmée.'),
        };
      }
      if (yes('wave')) {
        // The iPhone app names no way of paying for a spot (125).
        return sellsDigitalInApp
            ? context.tr('Mise en avant payée par Wave : elle est programmée.')
            : context.tr('Votre mise en avant est programmée.');
      }
      final start = DateTime.tryParse(s('starts_at'))?.toLocal();
      return context.tr('Votre mise en avant est validée : elle commence le {date}.', {
        'date': start == null ? '' : DateFormat('dd/MM, HH:mm', 'en').format(start),
      });
    case 'spot_refused':
      return context.tr('Votre demande de mise en avant n\'a pas été retenue.');
    // 144: the platform's hand on a spot.
    case 'spot_changed':
      return context.tr('Marakaj a changé l\'article de votre mise en avant : {name}.', {'name': s('name')});
    case 'spot_stopped':
      return context.tr('Marakaj a arrêté votre mise en avant.');
    case 'new_device':
      return context.tr(
          'Nouvelle connexion à votre compte sur {device}. Ce n\'était pas vous ? Ouvrez Compte › Sécurité et fermez les autres appareils.',
          {'device': s('device')});
    case 'org_closed':
      // 128: its owner deleted their account, and the business with it.
      return context.tr('« {shop} » a fermé sur Marakaj : vous n\'en faites plus partie. Votre compte reste le vôtre.', {'shop': s('shop')});
    case 'pro_active':
      // 128: bought in the App Store or on Google Play — the store's own
      // name, which every build may say.
      if (s('store') == 'apple') {
        return context.tr('Marakaj Pro est actif, payé sur l\'App Store, jusqu\'au {date}.', {'date': date('until')});
      }
      if (s('store') == 'google') {
        return context.tr('Marakaj Pro est actif, payé sur Google Play, jusqu\'au {date}.', {'date': date('until')});
      }
      // The iPhone app names no way of paying for Pro (125).
      return yes('card') && sellsDigitalInApp
          ? context.tr('Marakaj Pro est actif, payé par carte, jusqu\'au {date}.', {'date': date('until')})
          : context.tr('Marakaj Pro est actif jusqu\'au {date}.', {'date': date('until')});
    case 'cauris_board':
      final league = _league(context, s('league'));
      final farm = s('league').startsWith('farm|');
      final top = [
        for (final t in (p['top'] is List ? p['top'] as List : const []))
          if (t is Map)
            '${t['rank']}. ${t['name'] ?? (farm ? context.tr('une ferme') : context.tr('une boutique'))} ${t['score']}',
      ].join(' · ');
      final rank = _ordinal(number('rank')?.toInt() ?? 0);
      final where = yes('first')
          ? context.tr('Vous êtes 1er, bravo ! Gardez la tête.')
          : number('gap') != null
              ? context.tr('Vous êtes {rank} : encore {gap} cauris pour la place devant.',
                  {'rank': rank, 'gap': s('gap')})
              : context.tr('Vous êtes {rank}.', {'rank': rank});
      return context.tr('🏆 {league} : {top}. {where}',
          {'league': league, 'top': top, 'where': where});
    case 'cauris_prize':
      final args = {
        'rank': _ordinal(number('rank')?.toInt() ?? 0),
        'league': _league(context, s('league')),
        'points': s('points'),
      };
      return yes('spot')
          ? context.tr('🏆 {rank} de la semaine en {league} ! +{points} cauris, et votre vitrine mise en avant 7 jours.', args)
          : context.tr('🏆 {rank} de la semaine en {league} ! +{points} cauris.', args);
    case 'unlock':
      return switch (s('step')) {
        'invoices' => context.tr('Factures débloquées : {n} articles en vente et {p} en photo.',
            {'n': s('articles'), 'p': s('photos')}),
        'production' => context.tr('Production débloquée : l\'étape Remplir est terminée.'),
        'credits' => context.tr('Carnet de crédit débloqué : {n} commandes terminées.',
            {'n': s('orders')}),
        _ => n.message,
      };
    // The platform's gifts (100).
    case 'cauris_gift' || 'cauris_promo':
      final note = s('note');
      final line = n.kind == 'cauris_promo'
          ? context.tr('Marakaj vous offre {n} cauris, à utiliser avant le {date}',
              {'n': s('points'), 'date': date('until')})
          : context.tr('Marakaj vous offre {n} cauris', {'n': s('points')});
      return note.isEmpty ? '$line.' : '$line: $note.';
    case 'feature_gift':
      return context.tr('Marakaj vous offre {tool} jusqu\'au {date}.', {
        'tool': s('feature') == 'pro_all'
            ? context.tr('Marakaj Pro complet')
            : PlanTerms.labelOf(s('feature')),
        'date': date('until'),
      });
    // A gift taken back from the command center's journal (105).
    case 'gift_undone':
      return s('feature').isEmpty
          ? context.tr('Marakaj a repris {n} cauris offerts.', {'n': s('points')})
          : context.tr('Marakaj a annulé l\'ouverture de {tool}.', {
              'tool': s('feature') == 'pro_all'
                  ? context.tr('Marakaj Pro complet')
                  : PlanTerms.labelOf(s('feature')),
            });
    case 'payout_changed':
      return s('what') == 'wave'
          ? context.tr('Le compte Wave de vos ventes a été changé')
          : context.tr('Le numéro qui reçoit l\'argent de vos ventes a été changé');
    case 'org_kind_changed':
      return context.tr('Le genre de votre activité a été changé');
    // Mara's switchboard (104): one of the business's tools shown, hidden
    // or set back to its default.
    case 'feature_rule':
      final tool = context.tr(s('label'));
      return switch (s('state')) {
        'hidden' => context.tr('Marakaj a masqué « {tool} » pour votre activité.', {'tool': tool}),
        'visible' => context.tr('Marakaj a rendu « {tool} » visible pour votre activité.', {'tool': tool}),
        _ => context.tr('Marakaj a remis « {tool} » comme par défaut pour votre activité.', {'tool': tool}),
      };
    // A Pro tool a rule hides came back to hidden when the business's
    // payment ended (104): the admin's rule applies; renewing brings it back.
    case 'feature_lapsed':
      return context.tr('Votre Marakaj Pro a pris fin : {tool} n\'est plus disponible pour votre activité.',
          {'tool': context.tr(s('label'))});
    // The applicant hears the decision on their request (107).
    case 'application_approved':
      return context.tr('Votre demande est acceptée : {name} est ouverte.', {'name': s('name')});
    case 'application_refused':
      return context.tr('Votre demande pour {name} est refusée : {reason}',
          // A ready reason (applications_screen.dart) reads in English too.
          {'name': s('name'), 'reason': context.tr(s('reason'))});
    // An older app's request, answered at once since 111: the person now
    // creates their business themselves.
    case 'application_update_app':
      return context.tr('Mettez à jour Marakaj : vous créez maintenant votre activité vous-même');
    // A followed vitrine's news (113): one ring a day, said again in it.
    case 'vitrine_news':
      final names = [for (final x in (p['names'] is List ? p['names'] as List : const [])) '$x'];
      final count = number('count')?.toInt() ?? names.length;
      if (count <= 1) {
        return yes('offer')
            ? context.tr('Prix en baisse chez {shop} : {name} à {price}',
                {'shop': s('shop'), 'name': names.isEmpty ? '' : names.first, 'price': money('price')})
            : context.tr('Nouveau chez {shop} : {name}',
                {'shop': s('shop'), 'name': names.isEmpty ? '' : names.first});
      }
      return context.tr('{n} nouveautés chez {shop} : {names}', {
        'n': count,
        'shop': s('shop'),
        'names': names.join(', ') + (count > names.length ? '…' : ''),
      });
    // A report answered by Mara (113).
    case 'report_handled':
      final answer = s('answer');
      return answer.isEmpty
          ? context.tr('Marakaj a traité votre signalement. Merci !')
          : context.tr('Marakaj a traité votre signalement : {answer}', {'answer': answer});
    // Mara changed the business's vitrine or its identity from the command
    // center, or took her change back (106).
    case 'mara_edited' || 'mara_undone':
      final undone = n.kind == 'mara_undone';
      if (s('what') == 'vitrine') {
        return undone
            ? context.tr('Marakaj a annulé sa modification de votre vitrine')
            : context.tr('Marakaj a modifié votre vitrine');
      }
      if (undone) {
        return context.tr('Marakaj a annulé sa modification de l\'identité de votre activité');
      }
      return context.tr('Marakaj a modifié l\'identité de votre activité : {what}',
          {'what': _identityWords(context, p['fields'])});
  }
  return n.message;
}

/// « nom, téléphone »: the identity's columns Mara changed (106), in words.
String _identityWords(BuildContext context, Object? fields) {
  final words = <String>[];
  for (final f in (fields is List ? fields : const [])) {
    final w = switch ('$f') {
      'name' => context.tr('nom'),
      'slug' => context.tr('adresse web'),
      'profile' => context.tr('type d\'activité'),
      'default_currency' => context.tr('monnaie'),
      'phone' => context.tr('téléphone'),
      'address' => context.tr('adresse'),
      'verified_at' || 'verified_by' => context.tr('vérification'),
      final other => other,
    };
    if (!words.contains(w)) words.add(w);
  }
  return words.join(', ');
}

/// « Boutiques · Ouagadougou · petites », from the league's key
/// (`retail|Ouagadougou|petites`, 086).
String _league(BuildContext context, String key) {
  final parts = key.split('|');
  if (parts.length < 3) return key;
  final size = switch (parts[2]) {
    'petites' => context.tr('petites'),
    'moyennes' => context.tr('moyennes'),
    'grandes' => context.tr('grandes'),
    final other => other,
  };
  return [
    parts[0] == 'farm' ? context.tr('Fermes') : context.tr('Boutiques'),
    parts[1],
    size,
  ].join(' · ');
}

/// 1st, 2nd, 3rd, 4th… 11th, 12th, 13th, 21st.
String _ordinal(int n) {
  final teen = n % 100 >= 11 && n % 100 <= 13;
  final suffix = teen
      ? 'th'
      : switch (n % 10) { 1 => 'st', 2 => 'nd', 3 => 'rd', _ => 'th' };
  return '$n$suffix';
}

/// Where a tap on a ring of the bell opens: the screen it is about, or null
/// when there is nothing more to see than the line itself (a message the
/// platform typed).
///
/// [isAdminOf] says whether the signed-in person answers for a business:
/// it decides, on a row from before 099 that does not say whom it was
/// written for, between the shop's « Commandes » and the customer's « Mes
/// commandes ». [profileOf] picks a farm's « À vendre » over a shop's
/// articles for low stock.
String? notificationTarget(
  NotificationRow n, {
  bool Function(String orgId)? isAdminOf,
  String? Function(String orgId)? profileOf,
}) {
  final org = n.orgId;
  final p = n.params;
  final to = p['to'] as String?;
  String inside(String rest) => Routes.inside(org!, rest);

  // An order's ring is the shop's or the customer's, whatever its kind.
  bool forShop() =>
      to == 'shop' || (to == null && org != null && (isAdminOf?.call(org) ?? false));

  switch (n.kind) {
    // 136: a trainer's bells open their inbox on the request; the
    // platform's, the console; the business's, its « Aide » page.
    case 'help_request' || 'help_reopened' || 'help_access' || 'help_access_ended' || 'help_closed':
      final id = p['request_id'];
      return id is String && RegExp(r'^[0-9a-f-]{36}$').hasMatch(id)
          ? '${Routes.trainerInbox}?demande=$id'
          : Routes.trainerInbox;
    case 'help_escalated':
      return Routes.consoleHelp;
    // 143: the business's requests, that one opened.
    case 'help_taken' || 'help_visit' || 'help_resolved':
      if (org == null) return null;
      final id = p['request_id'];
      return id is String && RegExp(r'^[0-9a-f-]{36}$').hasMatch(id)
          ? inside('aide/demandes?demande=$id')
          : inside('aide/demandes');
    case 'courier_refused' || 'courier_photo':
      return Routes.becomeCourier;
    case 'courier_application':
      return Routes.consoleCouriers;
    // 129: the new account's fiche in « Personnes » (searched for by its
    // e-mail or number, then opened), the list when the row names nobody.
    case 'new_user':
      final id = p['user_id'];
      final q = '${p['contact'] ?? p['name'] ?? ''}';
      final query = {
        if (q.isNotEmpty) 'q': q,
        if (id is String && id.isNotEmpty) 'personne': id,
      };
      return query.isEmpty
          ? Routes.consolePeople
          : Uri(path: Routes.consolePeople, queryParameters: query).toString();
    case 'courier_approved' || 'courier_suspended' || 'courier_pending' ||
          'delivery_cancelled' || 'delivery_available' || 'courier_shop_added' ||
          'courier_cash_received' || 'courier_idle':
      return Routes.courier;
    // 115: the dossier received opens its progress.
    case 'courier_received':
      return Routes.becomeCourier;
    case 'test_push' || 'phone_verified':
      return null;
    case 'new_device':
      return Routes.security;
    case 'org_application':
      return Routes.applications;
    case 'application_update_app':
      return Routes.createBusiness;
    case 'spot_requested' || 'spot_paid':
      return Routes.consoleFeatured;
    case 'platform_message' || 'report_handled':
      return null;
    // A followed vitrine's news (113): the vitrine, which the follower is
    // not of.
    case 'vitrine_news':
      final slug = p['slug'];
      return slug is String && slug.isNotEmpty ? Routes.storefront(slug) : null;
    // 183: the guest's confirmation opens « Mes invitations », where the photos go.
    case 'event_presence_guest':
      return Routes.myInvitations;
    // 185: the cancelled event's ticket, or its invitation
    case 'event_cancelled_buyer':
      return Routes.myTickets;
    case 'event_cancelled_guest':
      return Routes.myInvitations;
  }
  if (org == null) return null;
  // The booking itself (125): its card in « Mes commandes », or its next
  // step in Commandes.
  final order = p['order_id'];
  final booking = n.kind.startsWith('booking_') ||
      (n.kind == 'new_order' && p['booking'] == true && p['at'] != null);
  if (booking && order is String && order.isNotEmpty) {
    final q = Uri.encodeQueryComponent(order);
    return forShop() ? '${inside('commandes')}?commande=$q' : '${Routes.myOrders}?commande=$q';
  }
  switch (n.kind) {
    case 'new_order' || 'order_withdrawn' || 'delivery_taken':
      return inside('commandes');
    // 159: the reminder opens « Invités », where each guest with a number has WhatsApp.
    case 'event_tomorrow' || 'event_presence':
      return inside('evenements/invites');
    case 'low_stock':
      if (profileOf?.call(org) == 'farm') return inside('a-vendre');
      final name = p['name'] as String?;
      return name == null || name.isEmpty
          ? inside('produits')
          : '${inside('produits')}?q=${Uri.encodeQueryComponent(name)}';
    case 'member_joined':
      return inside('equipe');
    case 'debt_settled':
      final customer = p['customer_id'] as String?;
      return customer == null ? inside('credits') : inside('credits/$customer');
    case 'tontine_ready':
      final tontine = p['tontine_id'] as String?;
      return tontine == null ? inside('tontines') : inside('tontines/$tontine');
    case 'unlock' || 'cauris_prize' || 'cauris_gift' || 'cauris_promo' ||
          'feature_gift' || 'gift_undone':
      return inside('chemin');
    case 'cauris_board':
      return inside('classement');
    case 'pro_active' || 'feature_lapsed':
      return inside('kaj-pro');
    case 'spot_approved' || 'spot_refused' || 'spot_changed' || 'spot_stopped':
      return Routes.orgSettings(org, part: 'vitrine');
    // What Mara changed, where the owner sees it (106).
    case 'mara_edited' || 'mara_undone':
      return Routes.orgSettings(org,
          part: p['what'] == 'vitrine' ? 'vitrine' : 'identite');
  }
  if (n.kind.startsWith('order_') || n.kind.startsWith('delivery_')) {
    return forShop() ? inside('commandes') : Routes.myOrders;
  }
  return Routes.org(org);
}
