import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/models/banquet_order.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/models/recipe.dart';
import 'package:chef_book/screens/recipe_edit_screen.dart';
import 'package:chef_book/utils/purchase_list.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('chefbook_cooking_loss');
    await DatabaseService.instance.init(path: dir.path, inMemory: true);
  });

  test('ужарка пересчитывает итоговый выход, но не сырой вес нетто', () {
    final recipe = Recipe(
      id: 'r-loss',
      name: 'Котлета',
      ingredients: [
        RecipeIngredient(productId: 'p1', productName: 'Фарш', nettoGrams: 300),
        RecipeIngredient(productId: 'p2', productName: 'Лук', nettoGrams: 200),
      ],
      cookingLossPercent: 20,
    );

    expect(recipe.rawNetWeight, 500);
    expect(recipe.finalOutputWeight, closeTo(400, 0.001));
    expect(recipe.outputWeightGrams, closeTo(400, 0.001));

    recipe.cookingLossPercent = 0;
    expect(recipe.finalOutputWeight, closeTo(500, 0.001));

    // Ручной выход порции по-прежнему имеет приоритет.
    recipe.yieldGrams = 350;
    recipe.cookingLossPercent = 20;
    expect(recipe.outputWeightGrams, 350);
  });

  test('процент ужарки ограничен диапазоном 0–80 и сохраняется в JSON', () {
    final recipe = Recipe(
      id: 'r-json',
      name: 'Блюдо',
      ingredients: [
        RecipeIngredient(productId: 'p1', productName: 'Продукт', nettoGrams: 1000),
      ],
      cookingLossPercent: 15,
    );
    final restored = Recipe.fromJson(recipe.toJson());
    expect(restored.cookingLossPercent, 15);
    expect(restored.finalOutputWeight, closeTo(850, 0.001));

    restored.cookingLossPercent = 120;
    expect(restored.safeCookingLossPercent, kMaxCookingLossPercent);
    expect(restored.finalOutputWeight, closeTo(200, 0.001));

    restored.cookingLossPercent = -5;
    expect(restored.safeCookingLossPercent, 0);

    restored.cookingLossPercent = double.nan;
    expect(restored.safeCookingLossPercent, 0);
  });

  test('список закупки не зависит от процента ужарки', () async {
    final db = DatabaseService.instance;
    await db.saveProduct(
      Product(
        id: 'p_loss',
        name: 'Мясо',
        grossWeight: 1000,
        nettoWeight: 800,
        price: 10,
      ),
    );
    final recipe = Recipe(
      id: 'r_purchase',
      name: 'Мясо жареное',
      ingredients: [
        RecipeIngredient(productId: 'p_loss', productName: 'Мясо', nettoGrams: 200),
      ],
      cookingLossPercent: 0,
    );
    await db.saveRecipe(recipe);

    final order = BanquetOrder(
      id: 'o_purchase',
      customer: 'Тест',
      guestCount: 1,
      dishes: [
        OrderDish(
          recipeId: recipe.id,
          dishName: recipe.name,
          yieldGrams: recipe.outputWeightGrams,
          portions: 1,
          pricePerPortion: 10,
        ),
      ],
    );

    final before = buildPurchaseList(order).items.single.grossGrams;

    recipe.cookingLossPercent = 40;
    await db.saveRecipe(recipe);

    final after = buildPurchaseList(order).items.single.grossGrams;
    expect(before, closeTo(250, 0.001));
    expect(after, closeTo(before, 0.001));
  });

  testWidgets('изменение ужарки на экране пересчитывает выход и КБЖУ на 100 г',
      (tester) async {
    final db = DatabaseService.instance;
    await db.saveProduct(
      Product(
        id: 'p_widget',
        name: 'Куриное филе',
        grossWeight: 1000,
        nettoWeight: 1000,
        price: 10,
        kcal: 100,
        protein: 20,
        fat: 2,
        carbs: 0,
      ),
    );
    final recipe = Recipe(
      id: 'r_widget',
      name: 'Филе жареное',
      ingredients: [
        RecipeIngredient(
          productId: 'p_widget',
          productName: 'Куриное филе',
          nettoGrams: 500,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(home: RecipeEditScreen(recipe: recipe)),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Расчёт на выход 500 г'), findsOneWidget);

    final lossField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.labelText == 'Ужарка / уварка, %',
    );
    expect(lossField, findsOneWidget);

    await tester.enterText(lossField, '25');
    await tester.pump();

    expect(find.textContaining('Расчёт на выход 375 г'), findsOneWidget);
    expect(find.textContaining('готовый выход: 375 г'), findsOneWidget);
    // Ккал на 100 г: 500 г × 100 ккал / 100 г = 500 ккал / 375 г × 100.
    expect(find.text('133,3'), findsOneWidget);
  });
}
