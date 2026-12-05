// The yearly plan's button counts the months it offers, and one month is in the singular. At the live prices
// (2 900 F a month, 29 900 F a year: 4 900 F saved, one month) the button said « Annuel · 1 mois offerts », and in
// English « Yearly · 1 months free » (found preparing the basics' tutorial on Marakaj Pro). As « 1 perte » (#316).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaj_app/core/access/plan_terms.dart';
import 'package:kaj_app/core/admin/admin_repository.dart';
import 'package:kaj_app/core/auth/models.dart';
import 'package:kaj_app/features/pro/pro_plans_screen.dart';
import 'package:kaj_app/l10n/strings.dart';

const _shop = OrgSummary(id: 'o1', name: 'Alimentation Le Baobab', profile: 'retail', roles: ['owner']);

Future<void> _open(WidgetTester tester, PlanTerms terms, {String lang = 'fr'}) async {
  tester.view.physicalSize = const Size(420, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    key: ValueKey('$lang ${terms.priceMonth} ${terms.priceYear}'),
    locale: Locale(lang),
    localizationsDelegates: Strings.localizationsDelegates,
    supportedLocales: Strings.supportedLocales,
    home: ProPlansScreen(org: _shop, terms: terms, admin: AdminRepository(null)),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

void main() {
  testWidgets('one month offered: « 1 mois offert », « 1 month free »', (tester) async {
    const live = PlanTerms(priceMonth: 2900, priceYear: 29900);
    await _open(tester, live);
    expect(find.text('Annuel · 1 mois offert'), findsOneWidget);
    expect(find.textContaining('1 mois offerts'), findsNothing);
    await _open(tester, live, lang: 'en');
    expect(find.text('Yearly · 1 month free'), findsOneWidget);
    expect(find.textContaining('1 months'), findsNothing);
  });

  testWidgets('two or more: in the plural, as before', (tester) async {
    await _open(tester, const PlanTerms(priceMonth: 2500, priceYear: 25000));
    expect(find.text('Annuel · 2 mois offerts'), findsOneWidget);
    await _open(tester, const PlanTerms(priceMonth: 2500, priceYear: 25000), lang: 'en');
    expect(find.text('Yearly · 2 months free'), findsOneWidget);
  });

  testWidgets('no saving: « Annuel » alone', (tester) async {
    await _open(tester, const PlanTerms(priceMonth: 2500, priceYear: 30000));
    expect(find.text('Annuel'), findsOneWidget);
    expect(find.textContaining('offert'), findsNothing);
  });
}
