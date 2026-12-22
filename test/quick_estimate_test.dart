import 'package:chef_book/models/app_settings.dart';
import 'package:chef_book/models/menu_template.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/models/recipe.dart';
import 'package:chef_book/utils/quick_estimate.dart';
import 'package:flutter_test/flutter_test.dart';

final DateTime _date = DateTime(2026, 1, 15);

Product _product(String id, {double price = 10}) => Product(
      id: id,
      name: 'Тестовый продукт $id',
      price: price,
      priceBase: PriceBase.perKg,
      grossWeight: 1000,
      nettoWeight: 1000,
    );

void main() {
  group('quickEstimateLineFromRecipe', () {
    test('себестоимость считается по простому продукту', () {
      final product = _product('p1', price: 10);
      final recipe = Recipe(
        id: 'r1',
        name: 'Простое блюдо',
        category: 'Салаты',
        yieldGrams: 150,
        salePrice: 12,
        ingredients: [
          RecipeIngredient(productId: 'p1', productName: product.name, nettoGrams: 200),
        ],
      );
      final line = quickEstimateLineFromRecipe(
        recipe: recipe,
        portions: 3,
        recipes: {'r1': recipe},
        products: {'p1': product},
        settings: AppSettings(),
        date: _date,
      );

      // 10 BYN/кг * 0.2 кг = 2 BYN за порцию.
      expect(line.costPerPortion, closeTo(2, 0.0001));
      expect(line.yieldGrams, 150);
      expect(line.portions, 3);
      expect(line.foodCost, closeTo(6, 0.0001));
      expect(line.lineTotal, closeTo(36, 0.0001));
    });

    test('себестоимость разворачивает полуфабрикат', () {
      final product = _product('p1', price: 20);
      final semi = Recipe(
        id: 'semi',
        name: 'Соус',
        isSemiFinished: true,
        yieldGrams: 200,
        ingredients: [
          RecipeIngredient(productId: 'p1', productName: product.name, nettoGrams: 200),
        ],
      );
      final dish = Recipe(
        id: 'r1',
        name: 'Блюдо с соусом',
        yieldGrams: 300,
        salePrice: 15,
        ingredients: [
          RecipeIngredient(subRecipeId: 'semi', productName: semi.name, nettoGrams: 100),
        ],
      );
      final recipes = {'r1': dish, 'semi': semi};
      final line = quickEstimateLineFromRecipe(
        recipe: dish,
        portions: 1,
        recipes: recipes,
        products: {'p1': product},
        settings: AppSettings(),
        date: _date,
      );

      // Полуфабрикат: 20 * 0.2 = 4 BYN. Блюдо берёт 100/200 = 0.5 П/Ф → 2 BYN.
      expect(line.costPerPortion, closeTo(2, 0.0001));
      expect(line.pricePerPortion, 15);
    });

    test('цена берётся из salePrice, если он положительный', () {
      final recipe = Recipe(id: 'r1', name: 'Блюдо', salePrice: 9.5, yieldGrams: 100);
      final line = quickEstimateLineFromRecipe(
        recipe: recipe,
        portions: 2,
        recipes: {'r1': recipe},
        products: const {},
        settings: AppSettings(baseMarkupPercent: 300),
        date: _date,
      );

      expect(line.pricePerPortion, 9.5);
    });

    test('при нулевом salePrice цена считается через наценку', () {
      final product = _product('p1', price: 10);
      final recipe = Recipe(
        id: 'r1',
        name: 'Блюдо',
        category: 'Горячее',
        yieldGrams: 200,
        salePrice: 0,
        ingredients: [
          RecipeIngredient(productId: 'p1', productName: product.name, nettoGrams: 200),
        ],
      );
      final settings = AppSettings(
        baseMarkupPercent: 250,
        categoryMarkups: {'Горячее': 100},
      );
      final line = quickEstimateLineFromRecipe(
        recipe: recipe,
        portions: 1,
        recipes: {'r1': recipe},
        products: {'p1': product},
        settings: settings,
        date: _date,
      );

      // Себестоимость 2 BYN, наценка категории 100% → цена 4 BYN.
      expect(line.costPerPortion, closeTo(2, 0.0001));
      expect(line.pricePerPortion, closeTo(4, 0.0001));
    });
  });

  group('QuickEstimateLine / QuickEstimateSummary', () {
    test('итоги считают маржу, фудкост и вес', () {
      final lines = [
        QuickEstimateLine(
          recipeId: 'r1',
          dishName: 'Первое',
          yieldGrams: 200,
          portions: 10,
          costPerPortion: 2,
          pricePerPortion: 6,
        ),
        QuickEstimateLine(
          recipeId: 'r2',
          dishName: 'Второе',
          yieldGrams: 150,
          portions: 5,
          costPerPortion: 4,
          pricePerPortion: 10,
        ),
      ];
      final summary = QuickEstimateSummary(lines: lines);

      expect(lines[0].foodCost, 20);
      expect(lines[0].lineTotal, 60);
      expect(summary.totalCost, 40);
      expect(summary.totalRevenue, 110);
      expect(summary.margin, 70);
      expect(summary.foodCostPercent, closeTo(40 / 110 * 100, 0.0001));
      expect(summary.totalWeightKg, closeTo(2.0 + 0.75, 0.0001));
    });

    test('пустая смета и нулевая выручка дают нули', () {
      final empty = QuickEstimateSummary(lines: []);
      expect(empty.totalCost, 0);
      expect(empty.totalRevenue, 0);
      expect(empty.margin, 0);
      expect(empty.foodCostPercent, 0);
      expect(empty.totalWeightKg, 0);

      final summary = QuickEstimateSummary(lines: [
        QuickEstimateLine(
          recipeId: 'r1',
          dishName: 'Бесплатное',
          yieldGrams: 100,
          portions: 5,
          costPerPortion: 3,
          pricePerPortion: 0,
        ),
      ]);
      expect(summary.totalCost, 15);
      expect(summary.totalRevenue, 0);
      expect(summary.margin, 0);
      expect(summary.foodCostPercent, 0);
    });

    test('нефинитные и отрицательные значения защищены', () {
      final line = QuickEstimateLine(
        recipeId: 'r1',
        dishName: 'Битая строка',
        yieldGrams: double.nan,
        portions: -5,
        costPerPortion: double.infinity,
        pricePerPortion: 10,
      );
      expect(line.foodCost, 0);
      expect(line.lineTotal, 0);
      expect(line.totalWeightKg, 0);

      final negative = QuickEstimateLine(
        recipeId: 'r2',
        dishName: 'Убыточное',
        yieldGrams: 100,
        portions: 1,
        costPerPortion: 10,
        pricePerPortion: 5,
      );
      expect(negative.foodCost, 10);
      expect(negative.lineTotal, 5);
      final summary = QuickEstimateSummary(lines: [negative]);
      expect(summary.margin, 0);
    });

    test('copyWith сохраняет recipeId и меняет нужные поля', () {
      final line = QuickEstimateLine(
        recipeId: 'r1',
        dishName: 'Блюдо',
        category: 'Салаты',
        yieldGrams: 100,
        portions: 2,
        costPerPortion: 3,
        pricePerPortion: 5,
      );
      final updated = line.copyWith(portions: 4, pricePerPortion: 7);

      expect(updated.recipeId, 'r1');
      expect(updated.dishName, 'Блюдо');
      expect(updated.category, 'Салаты');
      expect(updated.yieldGrams, 100);
      expect(updated.portions, 4);
      expect(updated.costPerPortion, 3);
      expect(updated.pricePerPortion, 7);
      expect(line.portions, 2);
    });
  });

  group('quickEstimateLinesFromTemplate', () {
    final product = _product('p1', price: 10);
    final dishA = Recipe(
      id: 'rA',
      name: 'Салат',
      category: 'Салаты',
      yieldGrams: 150,
      salePrice: 8,
      ingredients: [
        RecipeIngredient(productId: 'p1', productName: product.name, nettoGrams: 100),
      ],
    );
    final dishB = Recipe(
      id: 'rB',
      name: 'Суп',
      category: 'Горячее',
      yieldGrams: 250,
      salePrice: 6,
      ingredients: [
        RecipeIngredient(productId: 'p1', productName: product.name, nettoGrams: 200),
      ],
    );
    final recipes = {'rA': dishA, 'rB': dishB};
    final products = {'p1': product};

    MenuTemplate templateWith(List<MenuTemplateItem> items, {int baseGuests = 10}) =>
        MenuTemplate(
          id: 't1',
          name: 'Банкет',
          baseGuestsCount: baseGuests,
          items: items,
        );

    test('масштабирует порции на количество гостей', () {
      final template = templateWith([
        MenuTemplateItem(
          id: 'i1',
          templateId: 't1',
          recipeId: 'rA',
          basePortions: 2,
        ),
      ], baseGuests: 10);
      final lines = quickEstimateLinesFromTemplate(
        template: template,
        guestCount: 25,
        recipes: recipes,
        products: products,
        settings: AppSettings(),
        date: _date,
      );

      expect(lines, hasLength(1));
      // 2 * 25 / 10 = 5 порций.
      expect(lines.first.portions, closeTo(5, 0.0001));
      expect(lines.first.dishName, 'Салат');
      expect(lines.first.category, 'Салаты');
      // Себестоимость порции 1 BYN (10 BYN/кг * 100 г) × 5 порций = 5 BYN.
      expect(lines.first.foodCost, closeTo(5, 0.0001));
    });

    test('пропускает отсутствующие рецепты и сохраняет дубликаты', () {
      final template = templateWith([
        MenuTemplateItem(id: 'i1', templateId: 't1', recipeId: 'missing', basePortions: 1),
        MenuTemplateItem(id: 'i2', templateId: 't1', recipeId: 'rA', basePortions: 1),
        MenuTemplateItem(id: 'i3', templateId: 't1', recipeId: 'rA', basePortions: 3),
      ]);
      final lines = quickEstimateLinesFromTemplate(
        template: template,
        guestCount: 10,
        recipes: recipes,
        products: products,
        settings: AppSettings(),
        date: _date,
      );

      expect(lines, hasLength(2));
      expect(lines[0].recipeId, 'rA');
      expect(lines[0].portions, closeTo(1, 0.0001));
      expect(lines[1].recipeId, 'rA');
      expect(lines[1].portions, closeTo(3, 0.0001));
    });

    test('без базовых гостей оставляет базовые порции', () {
      final template = templateWith([
        MenuTemplateItem(id: 'i1', templateId: 't1', recipeId: 'rB', basePortions: 4),
      ], baseGuests: 0);
      final lines = quickEstimateLinesFromTemplate(
        template: template,
        guestCount: 20,
        recipes: recipes,
        products: products,
        settings: AppSettings(),
        date: _date,
      );

      expect(lines, hasLength(1));
      expect(lines.first.portions, 4);
    });
  });
}
