import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/data/waste_norms.dart';
import 'package:chef_book/models/banquet_order.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/models/recipe.dart';
import 'package:chef_book/utils/purchase_categories.dart';
import 'package:chef_book/utils/purchase_list.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final source = await File(WasteNorms.assetPath).readAsString();
    WasteNorms().loadFromString(source);

    final dir = await Directory.systemTemp.createTemp('chefbook_purchase_groups');
    await DatabaseService.instance.init(path: dir.path);
    WasteNorms().loadFromString(source);

    final db = DatabaseService.instance;
    final products = [
      Product(
        id: 'p_orange',
        name: 'Апельсин',
        category: 'Овощи и фрукты',
        price: 10,
      ),
      Product(
        id: 'p_apple',
        name: 'Яблоко',
        category: 'Овощи и фрукты',
        price: 10,
      ),
      Product(
        id: 'p_beef',
        name: 'Говядина',
        category: 'Мясо и птица',
        price: 20,
      ),
      Product(
        id: 'p_fish',
        name: 'Судак',
        category: 'Рыба и морепродукты',
        price: 20,
      ),
      Product(
        id: 'p_milk',
        name: 'Молоко',
        category: 'Молочные продукты',
        price: 5,
      ),
      Product(
        id: 'p_grain',
        name: 'Гречка',
        category: 'Бакалея и крупы',
        price: 4,
      ),
      Product(
        id: 'p_sauce',
        name: 'Соус',
        category: 'Масла и соусы',
        price: 4,
      ),
      Product(
        id: 'p_spice',
        name: 'Перец',
        category: 'Специи и зелень',
        price: 4,
      ),
      Product(
        id: 'p_other',
        name: 'Авторский микс',
        category: 'Авторское',
        price: 4,
      ),
      Product(
        id: 'p_default',
        name: 'Пакет',
        price: 1,
      ),
      Product(
        id: 'p_water',
        name: 'Вода',
        category: 'Прочее',
        price: 100,
        isExcludedFromPurchase: true,
      ),
      Product(
        id: 'p_salt',
        name: 'Соль',
        category: 'Прочее',
        price: 100,
        isExcludedFromPurchase: true,
      ),
    ];
    for (final product in products) {
      await db.saveProduct(product);
    }

    await db.saveRecipe(Recipe(
      id: 'r_groups',
      name: 'Тестовое блюдо',
      ingredients: [
        for (final product in products)
          RecipeIngredient(
            productId: product.id,
            productName: product.name,
            nettoGrams: product.id == 'p_water'
                ? 197
                : product.id == 'p_salt'
                    ? 6
                    : 100,
          ),
      ],
    ));
  });

  tearDownAll(() async {
    await DatabaseService.instance.close();
  });

  BanquetOrder order() => BanquetOrder(
        id: 'order_groups',
        customer: 'Тест',
        eventDate: DateTime(2026, 1, 15),
        dishes: [
          OrderDish(
            recipeId: 'r_groups',
            dishName: 'Тестовое блюдо',
            yieldGrams: 1000,
            portions: 1,
            pricePerPortion: 1,
          ),
        ],
      );

  test('исключённые продукты не попадают в закупку и итог', () {
    final list = buildPurchaseList(order());

    expect(
      list.items.where((item) => item.productId == 'p_water'),
      isEmpty,
    );
    expect(
      list.items.where((item) => item.productId == 'p_salt'),
      isEmpty,
    );
    expect(
      list.excludedItems.map((item) => item.productId),
      containsAll(<String>['p_water', 'p_salt']),
    );
    expect(list.excludedSummary, 'Вода — 197 г, Соль — 6 г');

    final includedCost = list.items.fold<double>(0, (sum, item) => sum + item.cost);
    expect(list.totalCost, closeTo(includedCost, 0.0001));
    expect(list.noPriceCount, 0);
  });

  test('категории идут по порядку прохода, позиции — по алфавиту', () {
    final list = buildPurchaseList(order());
    final groups = list.groups;

    expect(
      groups.map((group) => group.title).toList(),
      [
        'Овощи и фрукты',
        'Мясо и птица',
        'Рыба и морепродукты',
        'Молочные продукты',
        'Бакалея и крупы',
        'Масла и соусы',
        'Специи и зелень',
        'Авторское',
        'Прочее',
      ],
    );
    expect(
      groups.first.items.map((item) => item.name).toList(),
      ['Апельсин', 'Яблоко'],
    );
    expect(
      groups.every((group) => group.items.isNotEmpty),
      isTrue,
    );
  });

  test('ранг категории устойчив к регистру и неизвестным названиям', () {
    expect(purchaseCategoryRank('Овощи и фрукты'), 0);
    expect(purchaseCategoryRank('Мясо и птица'), 1);
    expect(purchaseCategoryRank('Рыба и морепродукты'), 1);
    expect(purchaseCategoryRank('Молочные продукты'), 2);
    expect(purchaseCategoryRank('Бакалея и крупы'), 3);
    expect(purchaseCategoryRank('Прочее'), 4);
    expect(purchaseCategoryRank('Неизвестная категория'), 4);
    expect(purchaseCategoryRank('  '), 4);
  });

  test('текст закупки содержит группы и сноску базовых расходников', () {
    final list = buildPurchaseList(order());
    final text = purchaseListText(order(), list);

    expect(text, contains('— Овощи и фрукты —'));
    expect(text, contains('1. Апельсин'));
    expect(text, contains('2. Яблоко'));
    expect(text, contains('Базовые расходники (не включены в закуп): '
        'Вода — 197 г, Соль — 6 г.'));
    expect(text.indexOf('Итого:'), lessThan(text.indexOf('Базовые расходники')));
  });
}
