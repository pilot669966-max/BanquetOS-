import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/main.dart';
import 'package:chef_book/models/app_settings.dart';
import 'package:chef_book/models/banquet_order.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/models/recipe.dart';
import 'package:chef_book/screens/banquet_screen.dart';
import 'package:chef_book/screens/product_edit_screen.dart';
import 'package:chef_book/screens/recipe_edit_screen.dart';
import 'package:chef_book/services/auth_service.dart';
import 'package:chef_book/theme/app_theme.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // Hive в тестах работает во временном каталоге (без path_provider).
    final dir = await Directory.systemTemp.createTemp('chefbook_test_db');
    await DatabaseService.instance.init(path: dir.path);
    // AuthGate стартует после инициализации AuthService: в тестах отдаём
    // пустое secure-хранилище, чтобы авто-стартовал активный триал.
    FlutterSecureStorage.setMockInitialValues({});
    await AuthService.instance.init();
  });



  testWidgets('Навигация: 4 вкладки и переключение тапом', (tester) async {
    await tester.pumpWidget(const ChefBookApp());
    await tester.pumpAndSettle();

    final nav = find.byType(BottomNavigationBar);
    // Стартовая вкладка — «Заказы».
    expect(find.descendant(of: nav, matching: find.text('Заказы')), findsOneWidget);
    expect(find.descendant(of: nav, matching: find.text('Кулинария')), findsOneWidget);
    expect(find.descendant(of: nav, matching: find.text('Продукты')), findsOneWidget);
    expect(find.descendant(of: nav, matching: find.text('Настройки')), findsOneWidget);

    // Тап по вкладке «Продукты» переключает экран.
    await tester.tap(find.descendant(of: nav, matching: find.text('Продукты')));
    await tester.pumpAndSettle();
    expect(find.text('Добавить вручную'), findsOneWidget);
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
      category: 'Салаты',
      ingredients: [RecipeIngredient(productId: 'p1', productName: 'Куриное филе', nettoGrams: 80)],
      yieldGrams: 220,
    );
    final recipe2 = Recipe.fromJson(recipe.toJson());
    expect(recipe2.category, 'Салаты');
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

  test('Модели: NaN/Infinity в формулах не просачиваются', () {
    final dish = OrderDish(
      recipeId: 'r1',
      dishName: 'Битое блюдо',
      yieldGrams: double.nan,
      portions: double.infinity,
      pricePerPortion: double.infinity,
    );
    expect(dish.totalWeightKg, 0);
    expect(dish.total, 0);

    final order = BanquetOrder(
      id: 'bad',
      customer: 'NaN',
      prepaymentPercent: double.nan,
      dishes: [dish],
    );
    expect(order.totalAmount, 0);
    expect(order.totalWeightKg, 0);
    expect(order.prepaymentSum, 0);
    expect(order.remainder, 0);

    final recipe = Recipe(
      id: 'r-nan',
      name: 'NaN',
      ingredients: [
        RecipeIngredient(productId: 'p1', productName: 'A', nettoGrams: double.nan),
        RecipeIngredient(productId: 'p1', productName: 'B', nettoGrams: -5),
      ],
    );
    expect(recipe.totalNettoGrams, 0);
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

  group('Узкий экран смартфона (320x568): без RenderFlex overflow', () {
    Future<void> pumpNarrow(WidgetTester tester, Widget widget) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(widget);
      await tester.pumpAndSettle();
    }

    testWidgets('4 основные вкладки', (tester) async {
      await pumpNarrow(tester, const ChefBookApp());
      final nav = find.byType(BottomNavigationBar);
      for (final label in ['Кулинария', 'Продукты', 'Настройки', 'Заказы']) {
        await tester.tap(find.descendant(of: nav, matching: find.text(label)));
        await tester.pumpAndSettle();
      }
    });

    Future<({Product product, Recipe recipe, BanquetOrder order})> seedData() async {
      final db = DatabaseService.instance;
      final product = Product(
        id: 'narrow_p',
        name: 'Куриное филе (охлаждённое) очень длинное название',
        grossWeight: 1200,
        nettoWeight: 1000,
        price: 14.5,
        kcal: 165,
        protein: 31,
        fat: 3.6,
        carbs: 0,
      );
      await db.saveProduct(product);
      final recipe = Recipe(
        id: 'narrow_r',
        name: 'Салат «Цезарь» с курицей и длинным названием',
        category: 'Салаты',
        yieldGrams: 250,
        salePrice: 12,
        ingredients: [
          RecipeIngredient(
            productId: product.id,
            productName: product.name,
            nettoGrams: 120,
          ),
        ],
      );
      await db.saveRecipe(recipe);
      final order = BanquetOrder(
        id: 'narrow_o',
        customer: 'ООО «БелТехСнаб» (Ковалёв А.В.)',
        guestCount: 30,
        eventDate: DateTime(2026, 12, 18),
        dishes: [
          OrderDish(
            recipeId: recipe.id,
            dishName: recipe.name,
            yieldGrams: 250,
            portions: 30,
            pricePerPortion: 12,
          ),
        ],
      );
      await db.saveOrder(order);
      return (product: product, recipe: recipe, order: order);
    }

    testWidgets('карточка блюда (ТТК)', (tester) async {
      // Hive пишет на диск через реальный async — внутри testWidgets нужен runAsync.
      final data = (await tester.runAsync(seedData))!;
      await pumpNarrow(
        tester,
        MaterialApp(
          theme: AppTheme.light,
          home: RecipeEditScreen(recipe: data.recipe),
        ),
      );
    });

    testWidgets('карточка продукта', (tester) async {
      final data = (await tester.runAsync(seedData))!;
      await pumpNarrow(
        tester,
        MaterialApp(
          theme: AppTheme.light,
          home: ProductEditScreen(product: data.product),
        ),
      );
    });

    testWidgets('смета банкета', (tester) async {
      final data = (await tester.runAsync(seedData))!;
      await pumpNarrow(
        tester,
        MaterialApp(
          theme: AppTheme.light,
          home: BanquetScreen(orderId: data.order.id),
        ),
      );
    });
  });
}
