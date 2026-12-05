import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kaj_app/core/auth/models.dart';
import 'package:kaj_app/features/pro/pro_plans_screen.dart';
import 'package:kaj_app/core/access/plan_terms.dart';
import 'package:kaj_app/features/pro/pro_strip.dart';

/// The small « Pro » at the top of every page of a business not on Kaj Pro,
/// for whoever can change that, and the page it opens.
const _owner = OrgSummary(
  id: 'o1',
  name: 'Elim Shop',
  profile: 'retail',
  roles: ['owner'],
);
const _clerk = OrgSummary(
  id: 'o1',
  name: 'Elim Shop',
  profile: 'retail',
  roles: ['employee'],
);
const _pro = OrgSummary(
  id: 'o1',
  name: 'Elim Shop',
  profile: 'retail',
  roles: ['owner'],
  plan: 'pro',
);

void main() {
  Future<void> pump(WidgetTester tester, OrgSummary org) async {
    final router = GoRouter(
      initialLocation: '/o/o1/produits',
      routes: [
        GoRoute(
          path: '/o/:id/produits',
          builder: (_, _) => ProStrip(
            org: org,
            child: Scaffold(appBar: AppBar(title: const Text('Articles'))),
          ),
        ),
        GoRoute(
          path: '/o/:id/kaj-pro',
          builder: (_, _) => const Scaffold(body: Text('page Marakaj Pro')),
        ),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
  }

  testWidgets('the owner of a Free business sees it over every page, and it '
      'opens Marakaj and Marakaj Pro side by side', (tester) async {
    await pump(tester, _owner);
    expect(find.byKey(const Key('pro-pill')), findsOneWidget);
    // An invitation, not a status: never a bare « PRO » a Free business
    // could take for the plan it is on.
    expect(find.text('Passer à Pro'), findsOneWidget);
    expect(find.text('PRO'), findsNothing);
    expect(
      find.text('Articles'),
      findsOneWidget,
      reason: 'the page is still all there, under the strip',
    );
    expect(
      tester.getTopLeft(find.byKey(const Key('pro-pill'))).dy,
      lessThan(tester.getTopLeft(find.text('Articles')).dy),
    );
    await tester.tap(find.byKey(const Key('pro-pill')));
    await tester.pumpAndSettle();
    expect(find.text('page Marakaj Pro'), findsOneWidget);
  });

  testWidgets('an employee, or a Pro business, sees no strip', (tester) async {
    await pump(tester, _clerk);
    expect(find.byKey(const Key('pro-pill')), findsNothing);
    await pump(tester, _pro);
    expect(find.byKey(const Key('pro-pill')), findsNothing);
  });

  test('the comparison reads the platform\'s terms', () {
    const terms = PlanTerms(
      freeMaxStaff: 2,
      proFeatures: ['delivery', 'analytics'],
    );
    final rows = {
      for (final (title, list) in ProPlansScreenRows.of(terms)) title: list,
    };
    expect(rows['Avec Marakaj Pro']!.map((r) => r.label), [
      PlanTerms.labelOf('delivery'),
      PlanTerms.labelOf('analytics'),
    ]);
    final staff = rows['Sans limite']!.first;
    expect(staff.free, '2');
    expect(staff.pro, 'Illimité');
    expect(
      rows['Pour tous']!.every((r) => r.free == true && r.pro == true),
      isTrue,
    );
  });

  test('« Pour tous » is the business\'s own; its Pro tools are the ones that fit it', () {
    const terms = PlanTerms(proFeatures: ['delivery', 'tontines', 'analytics']);
    Map<String, List<String>> rows(String profile) => {
          for (final (title, list) in ProPlansScreenRows.of(terms, profile: profile))
            title: [for (final r in list) r.label],
        };

    // A shop: as it was.
    expect(rows('retail')['Pour tous'], contains('Caisse, articles et stock'));
    expect(rows('retail')['Pour tous'], contains('Logo de la boutique'));
    expect(rows('retail')['Avec Marakaj Pro'], hasLength(3));

    // A farm: its animals and crops, its own logo; it was the shop's list.
    final farm = rows('farm');
    expect(farm['Pour tous'], contains('Animaux, bandes et cultures'));
    expect(farm['Pour tous'], contains('Logo de la ferme'));
    expect(farm['Pour tous'], isNot(contains('Logo de la boutique')));

    // An association (and a legacy church): members and dues, no till, no
    // shop's logo, and no delivery among its Pro tools.
    for (final profile in ['association', 'church']) {
      final a = rows(profile);
      expect(a['Pour tous'], contains('Membres et cotisations'), reason: profile);
      expect(a['Pour tous'], isNot(contains('Caisse, articles et stock')), reason: profile);
      expect(a['Pour tous'], isNot(contains('Logo de la boutique')), reason: profile);
      expect(a['Avec Marakaj Pro'], [PlanTerms.labelOf('tontines'), PlanTerms.labelOf('analytics')],
          reason: profile);
    }
  });
}
