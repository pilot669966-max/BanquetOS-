import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/data/waste_norms.dart';
import 'package:chef_book/models/banquet_order.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/models/recipe.dart';
import 'package:chef_book/utils/purchase_list.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // Читаем реальный asset с диска: тест не зависит от rootBundle.
    final source = await File(WasteNorms.assetPath).readAsString();
    WasteNorms().loadFromString(source);

    final dir =
        await Directory.systemTemp.createTemp('chefbook_waste_norms_test_db');
    await DatabaseService.instance.init(path: dir.path);

    // DatabaseService.init() мог сам инициализировать WasteNorms через
    // rootBundle; повторно применяем файл, чтобы состав норм был предсказуем.
    WasteNorms().loadFromString(source);
  });

  group('Сезонные нормы: граничные даты', () {
    double? percent(String name, DateTime date, [String? variant]) =>
        WasteNorms().findWastePercent(name, date, variant);

    test('Картофель: границы всех сезонов', () {
      // Молодой картофель (июнь — август).
      expect(percent('Картофель', DateTime(2026, 6, 15)), 20);
      expect(percent('Картофель', DateTime(2026, 8, 31)), 20);
      // С 1 сентября по 31 октября.
      expect(percent('Картофель', DateTime(2026, 9, 1)), 25);
      expect(percent('Картофель', DateTime(2026, 10, 15)), 25);
      expect(percent('Картофель', DateTime(2026, 10, 31)), 25);
      // С 1 ноября по 31 декабря.
      expect(percent('Картофель', DateTime(2026, 11, 1)), 30);
      expect(percent('Картофель', DateTime(2026, 11, 15)), 30);
      expect(percent('Картофель', DateTime(2026, 12, 31)), 30);
      // С 1 января по 28 (29) февраля.
      expect(percent('Картофель', DateTime(2026, 1, 1)), 35);
      expect(percent('Картофель', DateTime(2026, 2, 28)), 35);
      expect(percent('Картофель', DateTime(2024, 2, 29)), 35);
      // С 1 марта — открытый конец сезона.
      expect(percent('Картофель', DateTime(2026, 3, 1)), 40);
      expect(percent('Картофель', DateTime(2026, 5, 31)), 40);
    });

    test('Морковь и свёкла: границы сезонов и алиасы', () {
      expect(percent('Морковь', DateTime(2026, 9, 15)), 20);
      expect(percent('Морковь столовая', DateTime(2026, 12, 31)), 20);
      expect(percent('МОРКОВЬ', DateTime(2026, 1, 1)), 25);
      expect(percent('Морковь', DateTime(2026, 6, 15)), 25);

      expect(percent('Свекла', DateTime(2026, 10, 15)), 20);
      expect(percent('Свёкла столовая', DateTime(2026, 1, 15)), 25);
    });

    test('По умолчанию выбирается очищенный/базовый вариант', () {
      // «Молодая пучковая (с ботвой)» — специальный вариант, не дефолт.
      expect(percent('Морковь', DateTime(2026, 10, 15)), 20);
      expect(percent('Морковь', DateTime(2026, 10, 15), 'с ботвой'), 50);

      // Круглогодичная норма лука: «Свежий очищенный».
      expect(percent('Лук репчатый', DateTime(2026, 7, 1)), 16);
    });

    test('Несопоставленный продукт — null', () {
      expect(percent('Куриное филе', DateTime(2026, 10, 15)), isNull);
      expect(percent('', DateTime(2026, 10, 15)), isNull);
      expect(percent('Несуществующий овощ', DateTime(2026, 1, 1)), isNull);
    });
  });

  group('Product: date-aware API', () {
    test('Сезонный продукт считается по норме на дату', () {
      final potato = Product(
        id: 'p_potato',
        name: 'Картофель',
        grossWeight: 1000,
        nettoWeight: 1000,
        price: 10,
      );

      expect(potato.wastePercentFor(DateTime(2026, 10, 15)), 25);
      expect(potato.wastePercentFor(DateTime(2026, 1, 15)), 35);
      expect(
        potato.wasteFactorFor(DateTime(2026, 10, 15)),
        closeTo(100 / 75, 0.0001),
      );
      expect(
        potato.wasteFactorFor(DateTime(2026, 1, 15)),
        closeTo(100 / 65, 0.0001),
      );

      expect(
        potato.grossFromNettoFor(1000, DateTime(2026, 10, 15)),
        closeTo(1000 * 100 / 75, 0.001),
      );
      expect(
        potato.grossFromNettoFor(1000, DateTime(2026, 1, 15)),
        closeTo(1000 * 100 / 65, 0.001),
      );
      expect(
        potato.pricePerKgNettoFor(DateTime(2026, 1, 15)),
        closeTo(10 * 100 / 65, 0.001),
      );
    });

    test('Несопоставленный продукт — fallback на ручные gross/netto', () {
      final chicken = Product(
        id: 'p_chicken',
        name: 'Куриное филе',
        grossWeight: 1200,
        nettoWeight: 1000,
      );

      expect(
        chicken.wastePercentFor(DateTime(2026, 1, 15)),
        closeTo(100 / 6, 0.001),
      );
      expect(
        chicken.wasteFactorFor(DateTime(2026, 1, 15)),
        closeTo(1.2, 0.0001),
      );
    });

    test('Старый JSON без новых полей открывается и работает', () {
      final legacy = Product.fromJson(<String, dynamic>{
        'id': 'legacy_p',
        'name': 'Старый продукт',
        'grossWeight': 1000,
        'nettoWeight': 900,
      });

      expect(legacy.category, Product.defaultCategory);
      expect(legacy.price, 0);
      expect(
        legacy.wastePercentFor(DateTime(2026, 10, 15)),
        closeTo(10, 0.001),
      );
    });

    test('Нетто из брутто: 1000 г брутто и 40% отхода дают 600 г', () {
      final date = DateTime(2026, 4, 15); // Картофель: с 1 марта — 40%.
      final potato = Product(
        id: 'p_potato_40',
        name: 'Картофель',
        grossWeight: 1000,
        nettoWeight: 1000,
        price: 10,
      );

      expect(potato.wastePercentFor(date), 40);
      expect(potato.nettoFromGrossFor(1000, date), closeTo(600, 0.001));
      expect(
        potato.pricePerKgNettoFor(date),
        closeTo(10 / 0.6, 0.001),
      );

      // Ручной fallback (нет нормы) даёт тот же результат.
      final manual = Product(
        id: 'p_manual_40',
        name: 'Куриное филе',
        grossWeight: 1000,
        nettoWeight: 600,
        price: 10,
      );
      expect(manual.wastePercentFor(date), closeTo(40, 0.001));
      expect(manual.nettoFromGrossFor(1000, date), closeTo(600, 0.001));
      expect(manual.pricePerKgNettoFor(date), closeTo(10 / 0.6, 0.001));
    });

    test('Отход 0%: нетто равно брутто, цена нетто равна цене брутто', () {
      final date = DateTime(2026, 4, 15);
      final product = Product(
        id: 'p_no_waste',
        name: 'Куриное филе',
        grossWeight: 1000,
        nettoWeight: 1000,
        price: 10,
      );

      expect(product.wastePercentFor(date), 0);
      expect(product.nettoFromGrossFor(1000, date), 1000);
      expect(product.pricePerKgGross, 10);
      expect(product.pricePerKgNettoFor(date), 10);
    });

    test('Цена за кг брутто: приведение базы цены к килограмму', () {
      final date = DateTime(2026, 4, 15);

      expect(
        Product(id: 'a', name: 'A', grossWeight: 1000, price: 10)
            .pricePerKgGross,
        closeTo(10, 0.001),
      );
      expect(
        Product(
          id: 'b',
          name: 'B',
          grossWeight: 1000,
          price: 2,
          priceBase: PriceBase.per100g,
        ).pricePerKgGross,
        closeTo(20, 0.001),
      );
      // 15 BYN за штуку весом 500 г -> 15 / 500 * 1000 = 30 BYN за кг.
      expect(
        Product(
          id: 'c',
          name: 'C',
          grossWeight: 500,
          price: 15,
          priceBase: PriceBase.perUnit,
        ).pricePerKgGross,
        closeTo(30, 0.001),
      );
      // Штучный продукт без веса — безопасный 0, без Infinity/NaN.
      final unitNoWeight = Product(
        id: 'd',
        name: 'D',
        grossWeight: 0,
        price: 15,
        priceBase: PriceBase.perUnit,
      );
      expect(unitNoWeight.pricePerKgGross, 0);
      expect(unitNoWeight.pricePerKgNettoFor(date), 0);
    });

    test('Отход ≥100% не даёт Infinity/NaN (максимум 99%)', () {
      final date = DateTime(2026, 4, 15);
      final product = Product(
        id: 'p_all_waste',
        name: 'Куриное филе',
        grossWeight: 1000,
        nettoWeight: 0,
        price: 10,
      );

      expect(Product.maxWastePercent, 99);
      expect(product.wastePercentFor(date), lessThanOrEqualTo(99));
      expect(product.wasteFactorFor(date).isFinite, isTrue);
      expect(product.wasteFactorFor(date), greaterThan(0));

      final netto = product.nettoFromGrossFor(1000, date);
      expect(netto.isFinite, isTrue);
      expect(netto, greaterThan(0));

      final priceNetto = product.pricePerKgNettoFor(date);
      expect(priceNetto.isFinite, isTrue);
      expect(priceNetto, greaterThan(0));
    });
  });

  group('Закупка: регрессия по eventDate', () {
    PurchaseItem itemFor(PurchaseList list, String productId) =>
        list.items.firstWhere((item) => item.productId == productId);

    BanquetOrder orderOn(DateTime date) => BanquetOrder(
          id: 'order_${date.year}_${date.month}',
          customer: 'Тест',
          eventDate: date,
          dishes: [
            OrderDish(
              recipeId: 'test_recipe',
              dishName: 'Тестовое блюдо',
              yieldGrams: 1000,
              portions: 1,
              pricePerPortion: 1,
            ),
          ],
        );

    test('Брутто картофеля зависит от даты заказа', () async {
      final db = DatabaseService.instance;
      await db.saveProduct(Product(
        id: 'test_potato',
        name: 'Картофель',
        grossWeight: 1000,
        nettoWeight: 1000,
        price: 10,
      ));
      await db.saveProduct(Product(
        id: 'test_chicken',
        name: 'Куриное филе',
        grossWeight: 1200,
        nettoWeight: 1000,
        price: 20,
      ));
      await db.saveRecipe(Recipe(
        id: 'test_recipe',
        name: 'Тестовое блюдо',
        ingredients: [
          RecipeIngredient(
            productId: 'test_potato',
            productName: 'Картофель',
            nettoGrams: 1000,
          ),
          RecipeIngredient(
            productId: 'test_chicken',
            productName: 'Куриное филе',
            nettoGrams: 1000,
          ),
        ],
      ));

      final january = buildPurchaseList(orderOn(DateTime(2026, 1, 15)));
      final october = buildPurchaseList(orderOn(DateTime(2026, 10, 15)));

      expect(
        itemFor(january, 'test_potato').grossGrams,
        closeTo(1000 * 100 / 65, 0.001),
      );
      expect(
        itemFor(october, 'test_potato').grossGrams,
        closeTo(1000 * 100 / 75, 0.001),
      );
      expect(
        itemFor(january, 'test_potato').grossGrams,
        greaterThan(itemFor(october, 'test_potato').grossGrams),
      );

      // Несезонный продукт не зависит от даты.
      expect(itemFor(january, 'test_chicken').grossGrams, closeTo(1200, 0.001));
      expect(itemFor(october, 'test_chicken').grossGrams, closeTo(1200, 0.001));
    });
  });
}
