import 'package:flutter_test/flutter_test.dart';

import 'package:chef_book/models/product.dart';
import 'package:chef_book/utils/formatters.dart';
import 'package:chef_book/utils/purchase_list.dart';

PurchaseItem _item({
  String productId = 'p1',
  String name = 'Продукт',
  ProductUnit unit = ProductUnit.kilogram,
  double grossGrams = 1000,
  double pricePerKgGross = 0,
  double pieceWeight = 0,
}) {
  return PurchaseItem(
    productId: productId,
    name: name,
    unit: unit,
    grossGrams: grossGrams,
    pricePerKgGross: pricePerKgGross,
    pieceWeight: pieceWeight,
  );
}

void main() {
  group('PurchaseItem.quantityLabel — масса', () {
    final cases = <double, String>{
      4: '4 г',
      197: '197 г',
      0.4: '0,4 г',
      3.6: '3,6 г',
      999: '999 г',
      999.6: '1 кг',
      1000: '1 кг',
      1005: '1,01 кг',
      1500: '1,5 кг',
      2345: '2,35 кг',
      2675: '2,68 кг',
      12345: '12,35 кг',
      9.95: '10 г',
    };

    cases.forEach((grams, expected) {
      test('grossGrams $grams → «$expected»', () {
        final item = _item(unit: ProductUnit.kilogram, grossGrams: grams);
        expect(item.quantityLabel, expected);
      });
    });
  });

  group('PurchaseItem.quantityLabel — объём', () {
    final cases = <double, String>{
      4: '4 мл',
      197: '197 мл',
      1500: '1,5 л',
      2345: '2,35 л',
    };

    cases.forEach((milliliters, expected) {
      test('grossGrams $milliliters → «$expected»', () {
        final item = _item(
          unit: ProductUnit.milliliter,
          grossGrams: milliliters,
        );
        expect(item.quantityLabel, expected);
      });
    });
  });

  group('PurchaseItem.quantityLabel — штучное', () {
    test('дробное количество: 460 г при весе штуки 100 г → «5 шт (расчёт: 4,6 шт)»', () {
      final item = _item(
        unit: ProductUnit.piece,
        grossGrams: 460,
        pieceWeight: 100,
      );
      expect(item.quantityLabel, '5 шт (расчёт: 4,6 шт)');
    });

    test('дробное количество: 450 г при весе штуки 100 г → «5 шт (расчёт: 4,5 шт)»', () {
      final item = _item(
        unit: ProductUnit.piece,
        grossGrams: 450,
        pieceWeight: 100,
      );
      expect(item.quantityLabel, '5 шт (расчёт: 4,5 шт)');
    });

    test('целое количество: 400 г при весе штуки 100 г → «4 шт»', () {
      final item = _item(
        unit: ProductUnit.piece,
        grossGrams: 400,
        pieceWeight: 100,
      );
      expect(item.quantityLabel, '4 шт');
    });

    test('эпсилон на границе: 400.0000001 г при весе штуки 100 г → «4 шт»', () {
      final item = _item(
        unit: ProductUnit.piece,
        grossGrams: 400.0000001,
        pieceWeight: 100,
      );
      expect(item.quantityLabel, '4 шт');
    });

    test('расчёт не противоречит закупке: 4,999 шт при весе штуки 100 г → «5 шт»', () {
      final item = _item(
        unit: ProductUnit.piece,
        grossGrams: 499.9,
        pieceWeight: 100,
      );
      expect(item.quantityLabel, '5 шт');
    });

    test('расчёт округляется вверх: 4,001 шт → «5 шт (расчёт: 4,01 шт)»', () {
      final item = _item(
        unit: ProductUnit.piece,
        grossGrams: 400.1,
        pieceWeight: 100,
      );
      expect(item.quantityLabel, '5 шт (расчёт: 4,01 шт)');
    });

    test('без pieceWeight (0) считается по массе: 1500 г → «1,5 кг»', () {
      final item = _item(
        unit: ProductUnit.piece,
        grossGrams: 1500,
        pieceWeight: 0,
      );
      expect(item.quantityLabel, '1,5 кг');
    });
  });

  group('capitalizeFirst', () {
    test('нижний регистр → первая заглавная', () {
      expect(capitalizeFirst('картофель'), 'Картофель');
    });

    test('ВЕРХНИЙ РЕГИСТР → «Куриное филе»', () {
      expect(capitalizeFirst('КУРИНОЕ ФИЛЕ'), 'Куриное филе');
    });

    test('лишние пробелы обрезаются', () {
      expect(capitalizeFirst('  молоко  3.2% '), 'Молоко 3.2%');
    });

    test('пустая строка остаётся пустой', () {
      expect(capitalizeFirst(''), '');
    });

    test('кавычка перед словом: первая буква становится заглавной', () {
      expect(capitalizeFirst('«масло» сливочное'), '«Масло» сливочное');
    });

    test('бренд/аббревиатура в начале сохраняется: «BBQ соус»', () {
      expect(capitalizeFirst('BBQ соус'), 'BBQ соус');
    });

    test('бренд/аббревиатура внутри сохраняется: «соус BBQ»', () {
      expect(capitalizeFirst('соус BBQ'), 'Соус BBQ');
    });

    test("смешанный регистр бренда сохраняется: McDonald's", () {
      expect(capitalizeFirst("McDonald's"), "McDonald's");
    });
  });

  group('PurchaseItem.displayName', () {
    test('«картофель» → «Картофель»', () {
      final item = _item(name: 'картофель');
      expect(item.displayName, 'Картофель');
    });
  });
}
