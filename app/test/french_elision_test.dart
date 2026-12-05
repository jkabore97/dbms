// French elides « de » and « que » before a vowel (« d’Abdoul », « qu’Aïcha »). A phrase that names
// someone or something put « de » before it as written: confirming a ticket request read « 6 000
// FCFA de Abdoul Ouédraogo », an order's notice « Nouvelle commande de Issouf », a member's screen
// « Ce que Aïcha voit ». translate() now elides them as it fills the phrase, in French only — with
// the phrase's own apostrophe (curly where it writes one, straight otherwise), and not before « ou »
// said as a w (« de Ouédraogo », « de Ouagadougou »).
import 'package:flutter_test/flutter_test.dart';
import 'package:kaj_app/core/l10n/tr.dart';

void main() {
  const paid = '{total} de {name} : vérifiez sur votre téléphone que l’argent est bien arrivé. Les billets partent alors à l’acheteur.';

  test('« de » before a vowel: « d’ »', () {
    expect(translate('fr', paid, {'total': '6 000 FCFA', 'name': 'Abdoul Ouédraogo'}),
        startsWith('6 000 FCFA d’Abdoul Ouédraogo : vérifiez'));
    expect(translate('fr', 'Nouvelle commande de {name} : {total}', {'name': 'Issouf', 'total': '2 500 FCFA'}),
        'Nouvelle commande d\'Issouf : 2 500 FCFA');
    for (final name in ['Ousmane', 'Élodie', 'Aïssata', 'Alimentation Wendkuni', 'oignons']) {
      expect(translate('fr', 'Photo de {name}', {'name': name}), 'Photo d\'$name', reason: name);
    }
  });

  test('« que » before a vowel: « qu’ »', () {
    expect(translate('fr', 'Ce que {name} voit', {'name': 'Aïcha'}), 'Ce qu\'Aïcha voit');
    expect(translate('fr', 'Ce que {name} verra', {'name': 'Mariam'}), 'Ce que Mariam verra');
  });

  test('before a consonant, h, y, a number or a quote: as written', () {
    for (final name in ['Mariam Sana', 'Boukary', 'Hamidou', 'Yacouba', '8 sacs', '« Ali »', '']) {
      expect(translate('fr', 'Photo de {name}', {'name': name}), 'Photo de $name', reason: name);
    }
  });

  test('« ou » before a vowel is said as a w: « de » stays; « ou » before a consonant elides', () {
    for (final name in ['Ouédraogo Issa', 'OUÉDRAOGO Issa', 'Ouagadougou', 'Ouattara', 'Ouahigouya']) {
      expect(translate('fr', 'Nouvelle commande de {name} : {total}', {'name': name, 'total': '2 500 FCFA'}),
          'Nouvelle commande de $name : 2 500 FCFA', reason: name);
      expect(translate('fr', paid, {'total': '6 000 FCFA', 'name': name}), startsWith('6 000 FCFA de $name : '), reason: name);
      expect(translate('fr', 'Ce que {name} verra', {'name': name}), 'Ce que $name verra', reason: name);
    }
    for (final name in ['Ousmane', 'Oumarou', 'Aïcha', 'Issouf', 'Élodie']) {
      expect(translate('fr', 'Nouvelle commande de {name} : {total}', {'name': name, 'total': '2 500 FCFA'}),
          'Nouvelle commande d\'$name : 2 500 FCFA', reason: name);
      expect(translate('fr', paid, {'total': '6 000 FCFA', 'name': name}), startsWith('6 000 FCFA d’$name : '), reason: name);
    }
  });

  test('the apostrophe is the phrase\'s own: straight beside a straight one, curly beside a curly one', () {
    expect(translate('fr', 'L\'invitation de {name}', {'name': 'Awa'}), 'L\'invitation d\'Awa');
    expect(translate('fr', 'L’invitation de {name}', {'name': 'Awa'}), 'L’invitation d’Awa');
    expect(translate('fr', 'Ce que {name} verra', {'name': 'Aïcha Sawadogo'}), 'Ce qu\'Aïcha Sawadogo verra',
        reason: 'no apostrophe in the phrase: the straight one, as most of the app writes it');
  });

  test('only the word itself: a word ending in « de » or « que » stays', () {
    expect(translate('fr', 'Commande {name}', {'name': 'Abdoul'}), 'Commande Abdoul');
    expect(translate('fr', 'Jusque {name}', {'name': 'Ouaga'}), 'Jusque Ouaga');
    expect(translate('fr', 'De {name} à vous', {'name': 'Awa'}), 'D\'Awa à vous', reason: 'with a capital');
    expect(translate('fr', 'de {n} articles, de {name}', {'n': 3, 'name': 'Issa'}), 'de 3 articles, d\'Issa',
        reason: 'each placeholder on its own value');
  });

  test('English stays English; a phrase with no English yet is French, and elided', () {
    const known = 'Nouvelle commande de {name} : {total}';
    final english = translate('en', known, {'name': 'Issouf', 'total': '2 500 FCFA'});
    expect(english, isNot(contains('d’')));
    expect(english, isNot(contains('d\'')));
    expect(english, contains('Issouf'));
    expect(translate('en', 'Une phrase sans anglais de {name}', {'name': 'Issouf'}), 'Une phrase sans anglais d\'Issouf');
  });
}
