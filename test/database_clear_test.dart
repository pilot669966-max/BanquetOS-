import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/models/app_settings.dart';
import 'package:chef_book/models/banquet_order.dart';
import 'package:chef_book/models/menu_template.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/models/recipe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final db = DatabaseService.instance;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('chefbook_clear_test');
    await db.init(path: dir.path);
  });

  setUp(() async {
    await db.clearAllData();
  });

  test('clearAllData очищает все коллекции и сбрасывает настройки', () async {
    await db.saveProduct(Product(id: 'p-clear', name: 'Тестовый продукт'));
    await db.saveRecipe(Recipe(id: 'r-clear', name: 'Тестовый рецепт'));
    await db.saveOrder(
      BanquetOrder(id: 'o-clear', customer: 'Тестовый заказ'),
    );
    await db.saveMenuTemplate(
      MenuTemplate(id: 't-clear', name: 'Тестовый шаблон'),
    );
    await db.saveIngredientAlias('тестовый ингредиент', 'p-clear');
    await db.saveSyncCursor(DateTime.utc(2026, 12, 20));
    await db.saveSettings(
      AppSettings(syncEnabled: true, baseMarkupPercent: 180),
    );

    expect(db.getProduct('p-clear'), isNotNull);
    expect(db.getRecipe('r-clear'), isNotNull);
    expect(db.getOrder('o-clear'), isNotNull);
    expect(db.getMenuTemplate('t-clear'), isNotNull);
    expect(db.getIngredientAlias('тестовый ингредиент'), 'p-clear');
    expect(db.getSyncCursor(), isNotNull);
    expect(db.getSettings().syncEnabled, isTrue);

    var notifications = 0;
    void listener() => notifications++;
    db.addListener(listener);
    addTearDown(() => db.removeListener(listener));

    await db.clearAllData();

    expect(db.getProducts(), isEmpty);
    expect(db.getRecipes(), isEmpty);
    expect(db.getOrders(), isEmpty);
    expect(db.getMenuTemplates(), isEmpty);
    expect(db.getIngredientAlias('тестовый ингредиент'), isNull);
    expect(db.getSyncCursor(), isNull);

    final reset = db.getSettings();
    expect(reset.syncEnabled, isFalse);
    expect(reset.baseMarkupPercent, 250);
    expect(reset.updatedAt, isNull);
    expect(reset.lastSyncAt, isNull);
    expect(db.hasLocalData(), isFalse);
    expect(notifications, greaterThan(0));
  });

  test('clearAllData на пустой базе не падает и оставляет настройки по умолчанию',
      () async {
    await db.clearAllData();
    await db.clearAllData();

    expect(db.getProducts(), isEmpty);
    expect(db.getSettings().syncEnabled, isFalse);
  });
}
