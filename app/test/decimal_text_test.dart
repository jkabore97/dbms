import 'package:flutter_test/flutter_test.dart';
import 'package:kaj_app/core/format/decimal.dart';

/// A number to be read, with a decimal comma in French (« 1,7 /jour »,
/// « 2,3 km », « 3,2 % »), a point in English.
void main() {
  test('exactly so many decimals, as toStringAsFixed, with the reader\'s mark', () {
    expect(fixedText(2.34, 1, language: 'fr'), '2,3');
    expect(fixedText(2.0, 1, language: 'fr'), '2,0');
    expect(fixedText(2.34, 1, language: 'en'), '2.3');
    expect(fixedText(1234.56, 1, language: 'fr'), '1234,6');
    expect(fixedText(-0.25, 2, language: 'fr'), '-0,25');
  });

  test('whole when it is; else up to so many decimals, trailing zeros dropped', () {
    expect(decimalText(12, language: 'fr'), '12');
    expect(decimalText(12.0, language: 'fr'), '12');
    expect(decimalText(1.7, language: 'fr'), '1,7');
    expect(decimalText(1.7, language: 'en'), '1.7');
    expect(decimalText(0.25, places: 2, language: 'fr'), '0,25');
    expect(decimalText(0.20, places: 2, language: 'fr'), '0,2');
    expect(decimalText(9.96, language: 'fr'), '10', reason: 'rounded to one place: 10');
    expect(decimalText(99.96, language: 'fr'), '100');
    expect(decimalText(120.4, places: 0, language: 'fr'), '120', reason: 'no decimals: its zeros are the number\'s');
  });
}
