import 'package:flutter_test/flutter_test.dart';
import 'package:kaj_app/core/format/units.dart';

/// A count's unit in the plural when the count is (seen filming: « 24
/// bouteille », « 2 sac donnés », and the other way « 1 têtes »). French
/// from two (« 1,5 litre »), English from anything but one.
void main() {
  group('French', () {
    String fr(num n, String? u) => unitFor(n, u, language: 'fr');

    test('the plural from two; one, one and a half and none are singular', () {
      expect(fr(24, 'bouteille'), 'bouteilles');
      expect(fr(2, 'sac'), 'sacs');
      expect(fr(1, 'sac'), 'sac');
      expect(fr(1.5, 'litre'), 'litre');
      expect(fr(0, 'sac'), 'sac');
      expect(fr(-3, 'sac'), 'sacs', reason: 'a correction counts as many');
    });

    test('French plurals: -au/-eu take an x, -al becomes -aux, -ou mostly an s', () {
      expect(fr(12, 'plateau'), 'plateaux');
      expect(fr(3, 'seau'), 'seaux');
      expect(fr(2, 'animal'), 'animaux');
      expect(fr(2, 'bocal'), 'bocaux');
      expect(fr(2, 'festival'), 'festivals');
      expect(fr(4, 'pneu'), 'pneus');
      expect(fr(3, 'chou'), 'choux');
      expect(fr(3, 'clou'), 'clous');
      expect(fr(2, 'oiseau'), 'oiseaux');
      expect(fr(2, 'tête'), 'têtes');
      expect(fr(2, 'pièce'), 'pièces');
    });

    test('as they are: measures, symbols, words already ending in s, x or z', () {
      for (final u in ['kg', 'g', 'L', 'l', 'ml', 'cl', 'm²', 'h', 'tas', 'noix', 'colis', '1 L', '400g', 'KG']) {
        expect(fr(5, u), u, reason: u);
      }
    });

    test('a unit with what is in it: its first word; any other phrase as typed', () {
      expect(fr(2, 'sac de 50 kg'), 'sacs de 50 kg');
      expect(fr(3, "seau d'eau"), "seaux d'eau");
      expect(fr(2, 'boîte à 6'), 'boîtes à 6');
      expect(fr(2, 'grand sac'), 'grand sac');
    });

    test('the case kept; nothing for nothing', () {
      expect(fr(2, 'Sac'), 'Sacs');
      expect(fr(2, 'SAC'), 'SACS');
      expect(fr(2, ''), '');
      expect(fr(2, null), '');
      expect(fr(2, '  sac '), 'sacs');
    });

    test('a unit with a bracket has its plural written already: as typed', () {
      expect(fr(2, 'sac(s)'), 'sac(s)');
      expect(fr(3, 'bouteille(s)'), 'bouteille(s)');
      expect(fr(2, 'sac (50 kg)'), 'sac (50 kg)');
      expect(fr(1, 'sac(s)'), 'sac(s)');
    });

    test('French unless English: pluralUnit on its own writes French', () {
      expect(pluralUnit('animal'), 'animaux');
      expect(pluralUnit('animal', language: 'fr'), 'animaux');
      expect(pluralUnit('animal', language: 'en'), 'animals');
    });
  });

  group('English', () {
    String en(num n, String? u) => unitFor(n, u, language: 'en');

    test('the plural for anything but one; livestock by the head', () {
      expect(en(1, 'bag'), 'bag');
      expect(en(0, 'bag'), 'bags');
      expect(en(1.5, 'litre'), 'litres');
      expect(en(3, 'bird'), 'birds');
      expect(en(10, 'head'), 'head');
      expect(en(2, 'kg'), 'kg');
    });

    test('English plurals, not French ones: -es, -ies, and an s for the rest', () {
      expect(en(2, 'box'), 'boxes');
      expect(en(3, 'bunch'), 'bunches');
      expect(en(2, 'glass'), 'glasses');
      expect(en(4, 'dish'), 'dishes');
      expect(en(2, 'berry'), 'berries');
      expect(en(5, 'tray'), 'trays', reason: 'a vowel before the y');
      expect(en(2, 'animal'), 'animals');
      expect(en(2, 'festival'), 'festivals');
      expect(en(12, 'plateau'), 'plateaus');
      expect(en(2, 'sac'), 'sacs');
      expect(en(2, 'bag of rice'), 'bags of rice');
      expect(en(2, 'Box'), 'Boxes');
      expect(en(2, 'BUNCH'), 'BUNCHES');
    });

    test('kept: a single final s (typed plural, the business\'s French), symbols, a bracket', () {
      for (final u in ['bags', 'tas', 'colis', 'kg', 'L', 'm²', '1 L', '400g', 'HEAD', 'sac(s)', 'bag(s)', 'grand sac']) {
        expect(en(5, u), u, reason: u);
      }
    });
  });
}
