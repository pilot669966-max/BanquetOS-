import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/models/menu_template.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/models/recipe.dart';
import 'package:chef_book/screens/estimates/quick_estimate_screen.dart';
import 'package:chef_book/utils/formatters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Finder _fieldByLabel(String label) => find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.labelText == label,
    );

Future<void> _tapAndSettle(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('chefbook_quick_est');
    final db = DatabaseService.instance;
    await db.init(path: dir.path, inMemory: true);
    await db.saveProduct(
      Product(
        id: 'p1',
        name: 'Ингредиент тестовый',
        price: 10,
        priceBase: PriceBase.perKg,
        grossWeight: 1000,
        nettoWeight: 1000,
      ),
    );
    await db.saveRecipe(
      Recipe(
        id: 'r1',
        name: 'Салат Цезарь',
        category: 'Салаты',
        yieldGrams: 150,
        salePrice: 8,
        ingredients: [
          RecipeIngredient(
            productId: 'p1',
            productName: 'Ингредиент тестовый',
            nettoGrams: 100,
          ),
        ],
      ),
    );
    await db.saveMenuTemplate(
      MenuTemplate(
        id: 'tpl-1',
        name: 'Банкет',
        tag: 'Банкет',
        baseGuestsCount: 10,
        items: [
          MenuTemplateItem(
            id: 'item-1',
            templateId: 'tpl-1',
            recipeId: 'r1',
            basePortions: 10,
          ),
        ],
      ),
    );
  });

  setUp(() async {
    final db = DatabaseService.instance;
    for (final order in db.getOrders()) {
      await db.deleteOrder(order.id);
    }
  });

  testWidgets('смета считает итоги, пересчитывается по порциям и создаёт заказ',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: QuickEstimateScreen(initialTemplateId: 'tpl-1')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Быстрый калькулятор сметы'), findsOneWidget);
    expect(find.text('Салат Цезарь'), findsOneWidget);

    // 10 порций: себестоимость 10, выручка 80, маржа 70, фудкост 12,5%, вес 1,5 кг.
    expect(find.text(AppFormats.money(10)), findsOneWidget);
    expect(find.text(AppFormats.money(80)), findsOneWidget);
    expect(find.text(AppFormats.money(70)), findsOneWidget);
    expect(find.text(AppFormats.percent(12.5)), findsOneWidget);
    expect(find.text(AppFormats.kg(1.5)), findsOneWidget);

    final portionsField = _fieldByLabel('Порции');
    await tester.ensureVisible(portionsField);
    await tester.enterText(portionsField, '20');
    await tester.pump();

    expect(find.text(AppFormats.money(20)), findsOneWidget);
    expect(find.text(AppFormats.money(160)), findsOneWidget);
    expect(find.text(AppFormats.money(140)), findsOneWidget);
    expect(find.text(AppFormats.kg(3)), findsOneWidget);

    await _tapAndSettle(tester, 'В заказ');
    expect(find.text('Заказчик / организация'), findsOneWidget);

    await tester.enterText(
      _fieldByLabel('Заказчик / организация'),
      'ООО Банкет',
    );
    await _tapAndSettle(tester, 'Создать заказ');

    final orders = DatabaseService.instance.getOrders();
    expect(orders, hasLength(1));
    final saved = orders.single;
    expect(saved.customer, 'ООО Банкет');
    expect(saved.guestCount, 10);
    expect(saved.dishes, hasLength(1));
    final dish = saved.dishes.single;
    expect(dish.recipeId, 'r1');
    expect(dish.dishName, 'Салат Цезарь');
    expect(dish.portions, 20);
    expect(dish.pricePerPortion, 8);
    expect(dish.yieldGrams, 150);
  });
}
