import 'package:chef_book/models/product.dart';
import 'package:chef_book/utils/product_name_match.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('productNameSimilarity', () {
    test('короткое название входит в уточнённое', () {
      expect(productNameSimilarity('лук', 'Лук репчатый'), greaterThanOrEqualTo(0.85));
      expect(
        productNameSimilarity('свинина', 'Свинина (окорок)'),
        greaterThanOrEqualTo(0.85),
      );
    });

    test('регистр, ё/е и порядок слов не влияют', () {
      expect(productNameSimilarity('Филе куриное', 'куриное филе'), 1.0);
      expect(productNameSimilarity('МЁД', 'мед'), 1.0);
    });

    test('опечатка даёт среднюю схожесть (зона уточнения)', () {
      final score = productNameSimilarity('картошка', 'Картофель');
      expect(score, greaterThanOrEqualTo(kClarifyMatchThreshold));
      expect(score, lessThan(kAutoMatchThreshold));
    });

    test('несвязанные названия ниже порога', () {
      expect(
        productNameSimilarity('зефир маршмеллоу', 'Лук репчатый'),
        lessThan(kClarifyMatchThreshold),
      );
      expect(productNameSimilarity('', 'Лук'), 0);
    });
  });

  group('matchProductsByName', () {
    final products = [
      Product(id: 'onion', name: 'Лук репчатый'),
      Product(id: 'green', name: 'Лук зелёный'),
      Product(id: 'pork', name: 'Свинина (окорок)'),
      Product(id: 'cheese', name: 'Сыр полутвёрдый'),
    ];

    test('сортирует по убыванию схожести и ограничивает топ', () {
      final matches = matchProductsByName('лук', products, limit: 2);
      expect(matches, isNotEmpty);
      expect(matches.length, lessThanOrEqualTo(2));
      expect(matches.first.score, greaterThanOrEqualTo(matches.last.score));
    });

    test('пустая строка не даёт совпадений', () {
      expect(matchProductsByName('  ', products), isEmpty);
    });
  });
}
