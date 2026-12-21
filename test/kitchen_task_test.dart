import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/models/banquet_order.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/models/recipe.dart';
import 'package:chef_book/screens/banquet_screen.dart';
import 'package:chef_book/utils/banquet_estimate.dart';
import 'package:chef_book/utils/formatters.dart';
import 'package:chef_book/utils/kitchen_task.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('chefbook_kitchen_task');
    await DatabaseService.instance.init(path: dir.path, inMemory: true);
    final db = DatabaseService.instance;
    await db.saveProduct(
      Product(id: 'onion', name: 'Лук репчатый', category: 'Овощи', price: 5),
    );
    await db.saveProduct(
      Product(id: 'sour', name: 'Сметана', category: 'Молочные', price: 8),
    );
    await db.saveRecipe(
      Recipe(
        id: 'r1',
        name: 'Салат',
        yieldGrams: 150,
        salePrice: 12.5,
        ingredients: [
          RecipeIngredient(productId: 'onion', productName: 'Лук', nettoGrams: 100),
          RecipeIngredient(productId: 'sour', productName: 'Сметана', nettoGrams: 30),
        ],
      ),
    );
    await db.saveRecipe(
      Recipe(
        id: 'r2',
        name: 'Суп',
        yieldGrams: 250,
        salePrice: 8,
        ingredients: [
          RecipeIngredient(productId: 'onion', productName: 'Лук', nettoGrams: 50),
        ],
      ),
    );
  });

  BanquetOrder sampleOrder() => BanquetOrder(
        id: 'order-kitchen',
        customer: 'ООО «Секретный заказчик» (Иванов И.И.)',
        guestCount: 10,
        eventDate: DateTime(2026, 5, 1),
        prepaymentPercent: 30,
        comment: 'Внутренняя заметка: заложить маржу 200%',
        dishes: [
          OrderDish(
            recipeId: 'r1',
            dishName: 'Салат',
            yieldGrams: 150,
            portions: 10,
            pricePerPortion: 12.5,
          ),
          OrderDish(
            recipeId: 'r2',
            dishName: 'Суп',
            yieldGrams: 250,
            portions: 10,
            pricePerPortion: 8,
          ),
        ],
      );

  test('граммы на гостя считаются от общего веса банкета', () {
    final order = sampleOrder();
    expect(order.totalWeightKg, 4);
    expect(order.gramsPerGuest, 400);

    order.guestCount = 0;
    expect(order.gramsPerGuest, 0);
  });

  test('клиентский экспорт содержит итог, предоплату и остаток без внутренних данных', () {
    final order = sampleOrder();
    final text = buildBanquetEstimateText(order);

    expect(text, contains(AppFormats.money(order.totalAmount)));
    expect(text, contains('Предоплата: ${AppFormats.money(order.prepaymentSum)}'));
    expect(text, contains('Остаток к доплате: ${AppFormats.money(order.remainder)}'));
    expect(text, isNot(contains('Себестоимость')));
    expect(text, isNot(contains('Наценка')));
    expect(text, isNot(contains('Брутто')));
    expect(text, isNot(contains('Внутренняя заметка')));
  });

  test('задание кухне суммирует ингредиенты и не содержит цен и заказчика', () {
    final order = sampleOrder();
    final summary = buildKitchenTaskSummary(order);
    final onion = summary.ingredients.firstWhere((line) => line.productId == 'onion');
    expect(onion.nettoGrams, 1500);
    expect(onion.quantityLabel, '1,5 кг');

    final text = buildKitchenTaskText(order, summary: summary);
    expect(text, contains('ЗАДАНИЕ ДЛЯ КУХНИ'));
    expect(text, contains('Салат'));
    expect(text, contains('Суп'));
    expect(text, contains('Лук репчатый — 1,5 кг'));
    expect(text, contains(AppFormats.kg(order.totalWeightKg)));
    expect(text, isNot(contains('Секретный заказчик')));
    expect(text, isNot(contains('BYN')));
    expect(text, isNot(contains('Цена')));
    expect(text, isNot(contains('Предоплата')));
    expect(text, isNot(contains('Внутренняя заметка')));
  });

  testWidgets('карточка заказа показывает граммы на гостя и выбор формата',
      (tester) async {
    final order = sampleOrder();
    await tester.runAsync(() => DatabaseService.instance.saveOrder(order));

    await tester.pumpWidget(
      const MaterialApp(home: BanquetScreen(orderId: 'order-kitchen')),
    );
    await tester.pumpAndSettle();

    expect(find.text('~400 г на гостя'), findsOneWidget);

    await tester.tap(find.byTooltip('Поделиться'));
    await tester.pumpAndSettle();
    expect(
      find.text('Коммерческое предложение (для клиента)'),
      findsOneWidget,
    );
    expect(find.text('Задание для кухни (для поваров)'), findsOneWidget);
  });
}
