import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/models/app_settings.dart';
import 'package:chef_book/models/banquet_order.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/models/recipe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final db = DatabaseService.instance;

  group('Безопасное чтение моделей и записей', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('chefbook_storage_read_');
      await db.init(path: dir.path);
    });

    tearDown(() async {
      await db.close();
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    test('Product.fromJson отклоняет некорректный id через FormatException',
        () {
      expect(
        () => Product.fromJson({'name': 'Без id'}),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => Product.fromJson({'id': 123, 'name': 'Числовой id'}),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => Product.fromJson({'id': '   ', 'name': 'Пустой id'}),
        throwsA(isA<FormatException>()),
      );
    });

    test('Recipe.fromJson пропускает повреждённые ингредиенты', () {
      final recipe = Recipe.fromJson({
        'id': 'r-nested',
        'name': 'Борщ',
        'category': 'soups',
        'ingredients': [
          'oops',
          42,
          {'productId': 7, 'productName': 'Плохой'},
          {
            'productId': 'p-good',
            'productName': 'Свёкла',
            'nettoGrams': 150,
          },
        ],
      });
      expect(recipe.ingredients, hasLength(1));
      expect(recipe.ingredients.single.productId, 'p-good');
      expect(recipe.ingredients.single.nettoGrams, 150);
      expect(
        () => Recipe.fromJson({'name': 'Без id'}),
        throwsA(isA<FormatException>()),
      );
    });

    test('BanquetOrder.fromJson пропускает повреждённые блюда', () {
      final order = BanquetOrder.fromJson({
        'id': 'o-nested',
        'customer': 'Клиент',
        'eventDate': DateTime.utc(2026, 12, 20).toIso8601String(),
        'status': 'newOrder',
        'dishes': [
          null,
          'oops',
          {'recipeId': 10},
          {
            'recipeId': 'r-1',
            'dishName': 'Борщ',
            'portions': 10,
            'yieldGrams': 250,
            'pricePerPortion': 5,
          },
        ],
      });
      expect(order.dishes, hasLength(1));
      expect(order.dishes.single.recipeId, 'r-1');
      expect(order.dishes.single.portions, 10);
      expect(
        () => OrderDish.fromJson({'dishName': 'Без id'}),
        throwsA(isA<FormatException>()),
      );
    });

    test('getProducts/getRecipes/getOrders пропускают повреждённые записи',
        () async {
      await Hive.box<Map>(DatabaseService.productsBox)
          .put('corrupt-product', {'id': 123});
      await Hive.box<Map>(DatabaseService.productsBox).put('valid-product', {
        'id': 'valid-product',
        'name': 'Валидный продукт',
      });
      expect(db.getProduct('corrupt-product'), isNull);
      expect(db.getProduct('valid-product')?.name, 'Валидный продукт');
      expect(
        db.getProducts().any((p) => p.id == 'corrupt-product'),
        isFalse,
      );
      expect(
        db.getProducts().any((p) => p.id == 'valid-product'),
        isTrue,
      );

      await Hive.box<Map>(DatabaseService.recipesBox)
          .put('corrupt-recipe', {'id': null});
      await Hive.box<Map>(DatabaseService.recipesBox).put('valid-recipe', {
        'id': 'valid-recipe',
        'name': 'Валидный рецепт',
      });
      expect(db.getRecipe('corrupt-recipe'), isNull);
      expect(
        db.getRecipes().any((r) => r.id == 'valid-recipe'),
        isTrue,
      );

      await Hive.box<Map>(DatabaseService.ordersBox)
          .put('corrupt-order', {'id': 9});
      await Hive.box<Map>(DatabaseService.ordersBox).put('valid-order', {
        'id': 'valid-order',
        'customer': 'Клиент',
        'eventDate': DateTime.utc(2026, 12, 20).toIso8601String(),
      });
      expect(db.getOrder('corrupt-order'), isNull);
      expect(
        db.getOrders().any((o) => o.id == 'valid-order'),
        isTrue,
      );

      await Hive.box<Map>(DatabaseService.settingsBox)
          .put('app_settings', {'baseMarkupPercent': 'bad'});
      expect(db.getSettings().baseMarkupPercent, 250);
    });
  });

  group('AppSettings updatedAt и слияние', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('chefbook_storage_merge_');
      await db.init(path: dir.path);
    });

    tearDown(() async {
      await db.close();
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    test('updatedAt сериализуется и читается со старыми данными без поля', () {
      final ts = DateTime.utc(2026, 12, 20, 10, 30);
      final encoded =
          AppSettings(baseMarkupPercent: 180, updatedAt: ts).toJson();
      final restored = AppSettings.fromJson(encoded);
      expect(restored.baseMarkupPercent, 180);
      expect(restored.updatedAt, ts);

      final legacy = AppSettings.fromJson({'baseMarkupPercent': 210});
      expect(legacy.baseMarkupPercent, 210);
      expect(legacy.updatedAt, isNull);
    });

    test('saveSettings обновляет updatedAt, touch:false сохраняет его',
        () async {
      final fixed = DateTime.utc(2025, 5, 1, 12);
      await db.saveSettings(
        AppSettings(baseMarkupPercent: 200, updatedAt: fixed),
        touch: false,
      );
      expect(db.getSettings().updatedAt, fixed);
      expect(db.getSettings().baseMarkupPercent, 200);

      await db.saveSettings(db.getSettings()..baseMarkupPercent = 220);
      final saved = db.getSettings();
      expect(saved.baseMarkupPercent, 220);
      expect(saved.updatedAt, isNotNull);
      expect(saved.updatedAt!.isAfter(fixed), isTrue);
    });

    test('mergeAll пропускает повреждённые записи и применяет остальные',
        () async {
      final ts = DateTime.now().toUtc().toIso8601String();
      final applied = await db.mergeAll({
        'products': [
          'not-a-map',
          {'id': 42, 'name': 'bad id'},
          {'id': '', 'name': 'empty id'},
          {'id': 'merge-product-1', 'name': 'Первый', 'updatedAt': ts},
          {'id': 'merge-product-2', 'name': 'Второй', 'updatedAt': ts},
        ],
        'recipes': [
          {'id': null},
          {'id': 'merge-recipe-1', 'name': 'Суп', 'updatedAt': ts},
        ],
        'orders': 'not-a-list',
      });
      expect(applied, 3);
      expect(db.getProduct('merge-product-1')?.name, 'Первый');
      expect(db.getProduct('merge-product-2')?.name, 'Второй');
      expect(db.getRecipe('merge-recipe-1')?.name, 'Суп');
    });

    test('mergeAll применяет только более новые записи', () async {
      final oldTs = DateTime.utc(2026, 1, 1);
      final newTs = oldTs.add(const Duration(hours: 1));
      await db.saveProduct(
        Product(
          id: 'merge-update',
          name: 'Новое локальное',
          updatedAt: newTs,
        ),
      );
      final applied = await db.mergeAll({
        'products': [
          {
            'id': 'merge-update',
            'name': 'Старое облако',
            'updatedAt': oldTs.toIso8601String(),
          },
          {
            'id': 'merge-fresh',
            'name': 'Свежее облако',
            'updatedAt': newTs.toIso8601String(),
          },
        ],
      });
      expect(applied, 1);
      expect(db.getProduct('merge-update')?.name, 'Новое локальное');
      expect(db.getProduct('merge-fresh')?.name, 'Свежее облако');
    });

    test('mergeAll не затирает локальные настройки более старыми данными',
        () async {
      final localTs = DateTime.utc(2026, 6, 1, 12);
      await db.saveSettings(
        AppSettings(baseMarkupPercent: 333, updatedAt: localTs),
        touch: false,
      );
      final older = localTs.subtract(const Duration(days: 1)).toIso8601String();
      await db.mergeAll({
        'settings': {
          'baseMarkupPercent': 111,
          'categoryMarkups': {'Супы': 50},
          'updatedAt': older,
        },
      });
      expect(db.getSettings().baseMarkupPercent, 333);
      expect(db.getSettings().categoryMarkups, isEmpty);

      // Старый облачный payload без updatedAt тоже не затирает настройки.
      await db.mergeAll({
        'settings': {'baseMarkupPercent': 222},
      });
      expect(db.getSettings().baseMarkupPercent, 333);
      expect(db.getSettings().updatedAt, localTs);

      // Более новые облачные настройки применяются.
      final newer = localTs.add(const Duration(days: 1));
      await db.mergeAll({
        'settings': {
          'baseMarkupPercent': 444,
          'categoryMarkups': {'Супы': 120},
          'recipeCategories': ['Супы', 'Десерты'],
          'updatedAt': newer.toIso8601String(),
          'lastSyncAt': localTs.toIso8601String(),
        },
      });
      final updated = db.getSettings();
      expect(updated.baseMarkupPercent, 444);
      expect(updated.categoryMarkups['Супы'], 120);
      expect(updated.recipeCategories, ['Супы', 'Десерты']);
      expect(updated.updatedAt, newer);
    });

    test('mergeAll не пишет сырой JSON и отбрасывает неизвестные поля',
        () async {
      final beforeMarkup = db.getSettings().baseMarkupPercent;
      final ts = DateTime.now().toUtc().toIso8601String();
      final futureTs = DateTime.now()
          .toUtc()
          .add(const Duration(days: 1))
          .toIso8601String();
      final applied = await db.mergeAll({
        'products': [
          {
            'id': 'rollback-product',
            'name': 'Нормализованный продукт',
            'updatedAt': ts,
          },
        ],
        'recipes': [
          {
            'id': 'rollback-recipe',
            'name': 'Нормализованный рецепт',
            'updatedAt': ts,
            // Неизвестное поле не должно сохраняться сырым JSON в Hive.
            'unsupported': Object(),
          },
        ],
        'settings': {
          'baseMarkupPercent': beforeMarkup + 100,
          'updatedAt': futureTs,
        },
      });
      expect(applied, 3);
      expect(db.getProduct('rollback-product')?.name, 'Нормализованный продукт');
      expect(db.getRecipe('rollback-recipe')?.name, 'Нормализованный рецепт');
      final exported = db.exportAll();
      final recipeJson = (exported['recipes'] as List)
          .cast<Map>()
          .firstWhere((entry) => entry['id'] == 'rollback-recipe');
      expect(recipeJson.containsKey('unsupported'), isFalse);
      expect(db.getSettings().baseMarkupPercent, beforeMarkup + 100);
    });

    test('saveProduct/saveProducts/saveRecipe/saveOrder обновляют updatedAt',
        () async {
      final old = DateTime.utc(2020, 1, 1);

      final product = Product(
        id: 'touch-product',
        name: 'Продукт',
        updatedAt: old,
      );
      await db.saveProduct(product);
      expect(db.getProduct('touch-product')!.updatedAt.isAfter(old), isTrue);

      final batchProduct = Product(
        id: 'touch-product-batch',
        name: 'Пакетный продукт',
        updatedAt: old,
      );
      await db.saveProducts([batchProduct]);
      expect(
        db.getProduct('touch-product-batch')!.updatedAt.isAfter(old),
        isTrue,
      );

      final recipe = Recipe(
        id: 'touch-recipe',
        name: 'Рецепт',
        updatedAt: old,
      );
      await db.saveRecipe(recipe);
      expect(db.getRecipe('touch-recipe')!.updatedAt.isAfter(old), isTrue);

      final order = BanquetOrder(
        id: 'touch-order',
        customer: 'Клиент',
        updatedAt: old,
      );
      await db.saveOrder(order);
      expect(db.getOrder('touch-order')!.updatedAt.isAfter(old), isTrue);
    });

    test('изменённые рецепт и заказ выигрывают слияние по updatedAt',
        () async {
      final now = DateTime.now().toUtc();
      final stale = now.subtract(const Duration(days: 30));
      final cloudTs = now.subtract(const Duration(days: 1)).toIso8601String();

      final recipe = Recipe(
        id: 'touch-merge-recipe',
        name: 'Локальный рецепт',
        updatedAt: stale,
      );
      await db.saveRecipe(recipe);

      final order = BanquetOrder(
        id: 'touch-merge-order',
        customer: 'Локальный клиент',
        updatedAt: stale,
      );
      await db.saveOrder(order);

      final applied = await db.mergeAll({
        'recipes': [
          {
            'id': 'touch-merge-recipe',
            'name': 'Старый рецепт из облака',
            'updatedAt': cloudTs,
          },
        ],
        'orders': [
          {
            'id': 'touch-merge-order',
            'customer': 'Старый клиент из облака',
            'updatedAt': cloudTs,
          },
        ],
      });
      expect(applied, 0);
      expect(db.getRecipe('touch-merge-recipe')?.name, 'Локальный рецепт');
      expect(db.getOrder('touch-merge-order')?.customer, 'Локальный клиент');
    });

    test('mergeAll считает настройки один раз и уведомляет один раз',
        () async {
      final future = DateTime.now().toUtc().add(const Duration(days: 1));
      var notifications = 0;
      void listener() => notifications++;
      db.addListener(listener);
      try {
        final applied = await db.mergeAll({
          'settings': {
            'baseMarkupPercent': 321,
            'updatedAt': future.toIso8601String(),
          },
        });
        expect(applied, 1);
        expect(notifications, 1);
        expect(db.getSettings().baseMarkupPercent, 321);

        final newerLocal = DateTime.now().toUtc().add(const Duration(days: 5));
        await db.saveSettings(
          AppSettings(baseMarkupPercent: 321, updatedAt: newerLocal),
          touch: false,
        );
        notifications = 0;
        final syncOnly = await db.mergeAll({
          'settings': {
            'baseMarkupPercent': 999,
            'updatedAt': future.toIso8601String(),
            'lastSyncAt': newerLocal
                .add(const Duration(days: 1))
                .toIso8601String(),
          },
        });
        expect(syncOnly, 1);
        expect(notifications, 1);
        expect(db.getSettings().baseMarkupPercent, 321);
      } finally {
        db.removeListener(listener);
      }
    });

    test('конкурентные mergeAll не перемежаются', () async {
      final base = DateTime.utc(2030, 1, 1);
      final newer = base.add(const Duration(hours: 1)).toIso8601String();
      final older = base.toIso8601String();

      final first = db.mergeAll({
        'products': [
          {
            'id': 'race-product',
            'name': 'Первая версия',
            'updatedAt': newer,
          },
        ],
      });
      final second = db.mergeAll({
        'products': [
          {
            'id': 'race-product',
            'name': 'Старая версия',
            'updatedAt': older,
          },
          {
            'id': 'race-second',
            'name': 'Вторая запись',
            'updatedAt': newer,
          },
        ],
      });
      final results = await Future.wait([first, second]);
      expect(results, [1, 1]);
      expect(db.getProduct('race-product')?.name, 'Первая версия');
      expect(db.getProduct('race-second')?.name, 'Вторая запись');
    });
  });

  group('DatabaseService — устойчивость init/close', () {
    test('сбой init закрывает открытые боксы и позволяет повторить init',
        () async {
      final dir =
          await Directory.systemTemp.createTemp('chefbook_storage_fail_');
      await db.close();
      Hive.init(dir.path);
      // Заранее открываем бокс с другим типом, чтобы init упал после products.
      await Hive.openBox<String>(DatabaseService.recipesBox);
      await expectLater(
        db.init(path: dir.path),
        throwsA(anything),
      );
      expect(db.isInitialized, isFalse);
      expect(Hive.isBoxOpen(DatabaseService.productsBox), isFalse);
      await Hive.box<String>(DatabaseService.recipesBox).close();

      // После устранения причины повторная инициализация проходит.
      await db.init(path: dir.path);
      expect(db.isInitialized, isTrue);
      expect(Hive.isBoxOpen(DatabaseService.productsBox), isTrue);
      await db.close();
      expect(db.isInitialized, isFalse);
      expect(Hive.isBoxOpen(DatabaseService.productsBox), isFalse);
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });
  });
}
