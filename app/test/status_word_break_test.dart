// The status picture never breaks a word in the middle. The poster (« Affiche ») set the
// shop « Alimentation Le Baobab » as « Alimentati / on Le / Baobab », in the picture and in
// its thumbnail (found filming the vitrine's tutorial): _FitText took the largest size at
// which the name fit its lines, and a word too wide for a line is split by Flutter at any
// letter, so the whole still « fit ». Each word must now fit a line on its own before a
// size is taken; the text then wraps only between words.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:kaj_app/core/storefront/storefront_repository.dart';
import 'package:kaj_app/features/storefront/share_vitrine.dart';
import 'package:kaj_app/l10n/strings.dart';

/// Real letters (as batch 137): the SDK's own Roboto, so a word that is too
/// wide on a phone is too wide here.
Future<void> _realFonts() async {
  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 6 && !Directory('${dir.path}/material_fonts').existsSync(); i++) {
    dir = dir.parent;
  }
  final fonts = Directory('${dir.path}/material_fonts');
  if (!fonts.existsSync()) return;
  final loader = FontLoader('Roboto');
  for (final f in const ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf', 'Roboto-Black.ttf']) {
    final file = File('${fonts.path}/$f');
    if (file.existsSync()) loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
  }
  await loader.load();
}

PublicShop _shop(String name) => PublicShop(
      orgId: '14400000-0000-0000-0000-000000000001',
      name: name,
      slug: 'boutique',
      profile: 'retail',
      blurb: 'Riz, sucre, huile et tout pour la maison, au coin de la rue.',
    );

const _items = [
  PublicItem(id: 'a', name: 'Huile 1 L', price: 1250, inStock: true),
  PublicItem(id: 'b', name: 'Lait en poudre 400 g', price: 2250, inStock: true),
  PublicItem(id: 'c', name: 'Riz parfumé 25 kg', price: 17500, inStock: true),
  PublicItem(id: 'd', name: 'Sucre 1 kg', price: 700, inStock: true),
];

/// Each word of [text], wherever it is drawn in the picture, on one line: the
/// boxes of a word split over two lines have two tops.
List<String> _brokenWords(WidgetTester tester, String text) {
  final broken = <String>[];
  final paragraphs = tester.renderObjectList<RenderParagraph>(find.byType(RichText))
      .where((p) => p.text.toPlainText() == text)
      .toList();
  expect(paragraphs, isNotEmpty, reason: '« $text » is in the picture');
  for (final p in paragraphs) {
    for (final m in RegExp(r'\S+').allMatches(text)) {
      final boxes = p.getBoxesForSelection(TextSelection(baseOffset: m.start, extentOffset: m.end));
      final tops = {for (final b in boxes) b.top.round()};
      if (tops.length > 1) broken.add('${m[0]} (${p.size.width.round()} px wide)');
    }
  }
  return broken;
}

Future<void> _pump(WidgetTester tester, String name, StatusDesign design) async {
  tester.view.physicalSize = StatusCard.size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: const Locale('fr'),
    localizationsDelegates: Strings.localizationsDelegates,
    supportedLocales: Strings.supportedLocales,
    home: StatusCard(shop: _shop(name), items: _items, design: design),
  ));
  await tester.pump();
}

void main() {
  setUpAll(_realFonts);

  for (final name in const [
    'Alimentation Le Baobab',
    'Quincaillerie Wendkuni',
    'Établissements Ouédraogo et Fils',
  ]) {
    testWidgets('« $name »: no word broken, in any of the five designs', (tester) async {
      final broken = <String>[];
      for (final d in StatusDesign.values) {
        await _pump(tester, name, d);
        expect(tester.takeException(), isNull, reason: d.name);
        broken.addAll(_brokenWords(tester, name).map((w) => '${d.name}: $w'));
      }
      expect(broken, isEmpty);
    });
  }

  testWidgets('the poster still sets a short name huge, on one line', (tester) async {
    await _pump(tester, 'Chez Awa', StatusDesign.affiche);
    final text = tester.widgetList<Text>(find.text('Chez Awa')).first;
    expect(text.style?.fontSize, 210, reason: 'its largest size: nothing to shrink for');
  });

  testWidgets('the poster: « Alimentation » whole, still large', (tester) async {
    await _pump(tester, 'Alimentation Le Baobab', StatusDesign.affiche);
    final text = tester.widgetList<Text>(find.text('Alimentation Le Baobab')).first;
    expect(text.style?.fontSize, greaterThanOrEqualTo(100), reason: 'shrunk only as far as the word needs');
    expect(text.style?.fontSize, lessThan(210));
  });
}
