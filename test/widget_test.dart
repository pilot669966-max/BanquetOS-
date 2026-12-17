import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/main.dart';
import 'package:chef_book/models/app_settings.dart';
import 'package:chef_book/models/banquet_order.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/models/recipe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // Hive в тестах работает во временном каталоге (без path_provider).
    final dir = await Directory.systemTemp.createTemp('chefbook_test_db');
    await DatabaseService.instance.init(path: dir.path);
  });

  tearDownAll(() async {
    await Hive.close();
  });

  testWidgets('Навигация: 4 вкладки и переключение тапом', (tester) async {
    await tester.pumpWidget(const ChefBookApp());
    await tester.pumpAndSettle();

    // Стартовая вкладка — «Заказы».
    expect(find.text('Заказы'), findsWidgets);
    expect(find.text('Кулинарная книга'), findsWidgets);
    expect(find.text('Продукты'), findsWidgets);
    expect(find.text('Настройки'), findsWidgets);

    // Тап по вкладке «Продукты» переключает экран.
    await tester.tap(find.text('Продукты').last);
    await tester.pumpAndSettle();
    expect(find.text('База сырья, брутто/нетто, цены BYN и КБЖУ\nбудут реализованы на Этапе 2.'),
        findsOneWidget);
  });

  test('Модели: сериализация JSON туда-обратно', () {
    final product = Product(
      id: 'p1',
      name: 'Куриное филе (охлажд.)',
      grossWeight: 1000,
      nettoWeight: 900,
      price: 12.5,
    );
    final product2 = Product.fromJson(product.toJson());
    expect(product2.name, product.name);
    expect(product2.wastePercent, closeTo(10, 0.001));
    expect(product2.pricePerKgNetto, closeTo(12.5 * 1000 / 900, 0.001));

    final recipe = Recipe(
      id: 'r1',
      name: 'Салат Цезарь',
      category: RecipeCategory.salads,
      ingredients: [RecipeIngredient(productId: 'p1', productName: 'Куриное филе', nettoGrams: 80)],
      yieldGrams: 220,
    );
    final recipe2 = Recipe.fromJson(recipe.toJson());
    expect(recipe2.category, RecipeCategory.salads);
    expect(recipe2.totalNettoGrams, 80);

    final order = BanquetOrder(
      id: 'o1',
      customer: 'ООО «БелТехСнаб» (Ковалёв А.В.)',
      guestCount: 30,
      status: OrderStatus.prepayment,
      prepaymentPercent: 30,
      dishes: [OrderDish(recipeId: 'r1', dishName: 'Салат Цезарь', yieldGrams: 220, portions: 30, pricePerPortion: 8)],
    );
    final order2 = BanquetOrder.fromJson(order.toJson());
    expect(order2.totalAmount, 240);
    expect(order2.totalWeightKg, closeTo(6.6, 0.001));
    expect(order2.prepaymentSum, closeTo(72, 0.001));
    expect(order2.remainder, closeTo(168, 0.001));
    expect(order2.status.labelWithPercent(30), 'Предоплата 30%');

    final settings = AppSettings(baseMarkupPercent: 250);
    final settings2 = AppSettings.fromJson(settings.toJson());
    expect(settings2.salePriceFromCost(10), 35);
    expect(settings2.foodCostPercent(10), closeTo(100 / 3.5, 0.001));
  });

  test('БД: сохранение и чтение продукта и настроек', () async {
    final db = DatabaseService.instance;
    final product = Product(id: 'test_p', name: 'Тестовый продукт', price: 5);
    await db.saveProduct(product);
    expect(db.getProduct('test_p')?.name, 'Тестовый продукт');

    final settings = db.getSettings();
    settings.baseMarkupPercent = 300;
    await db.saveSettings(settings);
    expect(db.getSettings().baseMarkupPercent, 300);

    await db.deleteProduct('test_p');
    expect(db.getProduct('test_p'), isNull);
  });
}

