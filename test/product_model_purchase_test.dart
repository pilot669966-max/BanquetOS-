import 'package:flutter_test/flutter_test.dart';

import 'package:chef_book/models/product.dart';

void main() {
  group('Product.isExcludedFromPurchase', () {
    test('по умолчанию false и сериализуется в JSON', () {
      final product = Product(id: 'p1', name: 'Вода');

      expect(product.isExcludedFromPurchase, isFalse);
      expect(product.toJson()['isExcludedFromPurchase'], isFalse);
    });

    test('copyWith умеет включать и выключать флаг', () {
      final product = Product(id: 'p1', name: 'Вода');

      final excluded = product.copyWith(isExcludedFromPurchase: true);
      expect(excluded.isExcludedFromPurchase, isTrue);
      expect(product.isExcludedFromPurchase, isFalse);

      final included = excluded.copyWith(isExcludedFromPurchase: false);
      expect(included.isExcludedFromPurchase, isFalse);
    });

    test('старая запись без поля читается как false', () {
      final json = Product(id: 'p1', name: 'Вода').toJson()
        ..remove('isExcludedFromPurchase');

      final restored = Product.fromJson(json);

      expect(restored.isExcludedFromPurchase, isFalse);
    });

    test('round-trip сохраняет true', () {
      final product = Product(
        id: 'p1',
        name: 'Вода',
        isExcludedFromPurchase: true,
      );

      final restored = Product.fromJson(product.toJson());

      expect(restored.isExcludedFromPurchase, isTrue);
    });

    test('небулево значение в JSON трактуется как false', () {
      final json = Product(id: 'p1', name: 'Вода').toJson()
        ..['isExcludedFromPurchase'] = 'true';

      expect(Product.fromJson(json).isExcludedFromPurchase, isFalse);
    });
  });
}
