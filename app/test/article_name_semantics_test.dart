import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaj_app/core/auth/models.dart';
import 'package:kaj_app/core/retail/models.dart';
import 'package:kaj_app/core/retail/retail_repository.dart';
import 'package:kaj_app/features/common/step_flow.dart';
import 'package:kaj_app/features/retail/article_flow.dart';
import 'package:kaj_app/l10n/strings.dart';

/// « Ajouter un article », its name, with the semantics tree on (on the web:
/// a screen reader, or anything that reads the page). The field was the
/// step's node while it stood alone; a hint under it (« La » matched « Lait
/// en poudre ») merged into that node or pushed the field into a new one.
/// The web engine builds a node anew when its role changes (a group that
/// turns into a button named « Lait en poudre »), and a new node is a new
/// <input>: the name emptied, letter after letter, or the field lost the
/// keyboard (seen filming the shop's tutorial; the semantics tree in the
/// browser read before and after). Now the field and the hints are each a
/// node of their own, and their parent stays what it was.

class _Shelf extends RetailRepository {
  _Shelf(this.shelf) : super(null);
  final List<Product> shelf;
  @override
  Future<List<Product>> products(String orgId, {bool activeOnly = true}) async => shelf;
  @override
  Future<Map<String, String>> photoKeys(String orgId) async => const {};
}

/// Every node under the field's step, depth first.
List<SemanticsNode> _all(SemanticsNode root) {
  final out = <SemanticsNode>[];
  void walk(SemanticsNode n) {
    out.add(n);
    n.visitChildren((c) {
      walk(c);
      return true;
    });
  }

  walk(root);
  return out;
}

const _powder = Product(id: 'p1', name: 'Lait en poudre', salePrice: 2250, quantity: 15);
const _condensed = Product(id: 'p2', name: 'Lait concentré', salePrice: 600, quantity: 4);

void main() {
  for (final (kind, org, shelf) in [
    ('shop, one hint', const OrgSummary(id: 's1', name: 'Boutique', profile: 'retail', roles: ['owner']), [_powder]),
    ('shop, two hints', const OrgSummary(id: 's1', name: 'Boutique', profile: 'retail', roles: ['owner']), [_powder, _condensed]),
    ('farm, one hint', const OrgSummary(id: 'f1', name: 'Ferme', profile: 'farm', roles: ['owner']), [_powder]),
    // An association's vitrine articles go through the same flow (134's
    // simpler one: a name, a price, a photo).
    ('association, one hint',
        const OrgSummary(id: 'a1', name: 'Entraide', profile: 'association', roles: ['owner']), [_powder]),
  ]) {
    testWidgets('$kind: the name field and its parent stay as they were when hints come',
        (tester) async {
      final semantics = tester.ensureSemantics();
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: Strings.localizationsDelegates,
        supportedLocales: Strings.supportedLocales,
        home: ArticleFlow(org: org, retail: _Shelf(shelf), forSale: true, store: MemoryFlowStore()),
      ));
      await tester.pumpAndSettle();

      SemanticsNode root() {
        var n = tester.getSemantics(find.byKey(const Key('article-name')));
        while (n.parent != null) {
          n = n.parent!;
        }
        return n;
      }

      SemanticsNode field() =>
          _all(root()).singleWhere((n) => n.flagsCollection.isTextField);

      /// What the web engine reads to choose a node's role (a group, a button…).
      String role(SemanticsNode n) {
        final d = n.getSemanticsData();
        return '${n.id} button=${d.flagsCollection.isButton} '
            'tap=${d.hasAction(SemanticsAction.tap)} label=${d.label}';
      }

      await tester.enterText(find.byKey(const Key('article-name')), 'L');
      await tester.pump();
      final alone = field().id;
      final parent = role(field().parent!);

      await tester.enterText(find.byKey(const Key('article-name')), 'La');
      await tester.pump();
      expect(find.text('Lait en poudre'), findsOneWidget, reason: 'the hints are there');
      expect(field().id, alone, reason: 'a new node is a new, empty <input> on the web');
      expect(field().value, 'La');
      expect(role(field().parent!), parent,
          reason: 'a hint merged into it made it a button, built anew around the field');

      // Each hint is a button of its own, beside the field and never inside
      // it or its parent: it can be reached and touched by itself.
      final hints = _all(root())
          .where((n) => n.flagsCollection.isButton && n.label.contains('Lait'))
          .toList();
      expect(hints, hasLength(shelf.length));
      for (final h in hints) {
        expect(h, isNot(field().parent));
        expect(_all(field()), isNot(contains(h)));
      }

      // Typed to the exact name: « Déjà dans vos … » under it, the same nodes.
      await tester.enterText(find.byKey(const Key('article-name')), 'Lait en poudre');
      await tester.pump();
      expect(find.byKey(const Key('article-known')), findsOneWidget);
      expect(field().id, alone);
      expect(role(field().parent!), parent);
      semantics.dispose();
    });
  }
}
