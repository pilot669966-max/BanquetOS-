import 'package:chef_book/models/product.dart';
import 'package:chef_book/models/recipe.dart';
import 'package:chef_book/models/scan_results.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ScannedItem.fromJson', () {
    test('читает корректные данные', () {
      final item = ScannedItem.fromJson({
        'name': '  Молоко 1 л ',
        'category': 'Молочное',
        'unit': 'шт',
        'quantity': '2,5',
        'pricePerUnit': '3.5',
        'totalWeightGrams': 1200,
      });
      expect(item.name, 'Молоко 1 л');
      expect(item.category, 'Молочное');
      expect(item.unit, ProductUnit.piece);
      expect(item.quantity, 2.5);
      expect(item.pricePerUnit, 3.5);
      expect(item.totalWeightGrams, 1200);
    });

    test('пустые и неожиданные поля не вызывают TypeError', () {
      final item = ScannedItem.fromJson({
        'name': 123,
        'category': null,
        'unit': false,
        'quantity': 'abc',
        'pricePerUnit': null,
        'totalWeightGrams': 'нет',
      });
      expect(item.name, '');
      expect(item.category, Product.defaultCategory);
      expect(item.unit, ProductUnit.kilogram);
      expect(item.quantity, 0.0);
      expect(item.pricePerUnit, 0);
      expect(item.totalWeightGrams, isNull);
    });

    test('отсутствующие поля заменяются значениями по умолчанию', () {
      final item = ScannedItem.fromJson({});
      expect(item.name, '');
      expect(item.category, Product.defaultCategory);
      expect(item.unit, ProductUnit.kilogram);
      expect(item.quantity, 0.0);
      expect(item.pricePerUnit, 0);
      expect(item.totalWeightGrams, isNull);
    });
  });

  group('KbjuResult.fromJson', () {
    test('читает корректные данные и строковые числа', () {
      final kbju = KbjuResult.fromJson({
        'kcal': '250,5',
        'protein': 10,
        'fat': '8.25',
        'carbs': null,
      });
      expect(kbju.kcal, 250.5);
      expect(kbju.protein, 10);
      expect(kbju.fat, 8.25);
      expect(kbju.carbs, 0);
    });

    test('неожиданные типы не вызывают TypeError', () {
      final kbju = KbjuResult.fromJson({
        'kcal': [],
        'protein': {'g': 5},
        'fat': true,
      });
      expect(kbju.isEmpty, isTrue);
    });
  });

  group('ScannedIngredient.fromJson', () {
    test('читает корректные данные', () {
      final ingredient = ScannedIngredient.fromJson({
        'name': '  Мука ',
        'nettoGrams': '150,5',
      });
      expect(ingredient.name, 'Мука');
      expect(ingredient.nettoGrams, 150.5);
    });

    test('неожиданные типы и отсутствие полей безопасны', () {
      final ingredient = ScannedIngredient.fromJson({
        'name': ['Мука'],
        'nettoGrams': null,
      });
      expect(ingredient.name, '');
      expect(ingredient.nettoGrams, 0);
    });
  });

  group('NormalizedIngredient.fromJson', () {
    test('читает корректные данные и фильтрует candidates', () {
      final norm = NormalizedIngredient.fromJson({
        'raw_name': ' масло ',
        'canonical_name': 'Масло сливочное',
        'amount': '50,5',
        'unit': 'г',
        'is_homonym': true,
        'needs_clarification': true,
        'candidates': [
          'Масло сливочное',
          42,
          null,
          '  ',
          ' Масло растительное ',
        ],
      });
      expect(norm.rawName, 'масло');
      expect(norm.canonicalName, 'Масло сливочное');
      expect(norm.amount, 50.5);
      expect(norm.unit, 'г');
      expect(norm.isHomonym, isTrue);
      expect(norm.needsClarification, isTrue);
      expect(norm.candidates, ['Масло сливочное', 'Масло растительное']);
    });

    test('неожиданные типы и отсутствующие поля безопасны', () {
      final norm = NormalizedIngredient.fromJson({
        'raw_name': ['масло'],
        'canonical_name': 5,
        'amount': null,
        'unit': 10,
        'is_homonym': 'да',
        'needs_clarification': 1,
        'candidates': 'не список',
      });
      expect(norm.rawName, '');
      expect(norm.canonicalName, isNull);
      expect(norm.amount, 0);
      expect(norm.unit, 'г');
      expect(norm.isHomonym, isFalse);
      expect(norm.needsClarification, isFalse);
      expect(norm.candidates, isEmpty);

      final empty = NormalizedIngredient.fromJson({});
      expect(empty.rawName, '');
      expect(empty.canonicalName, isNull);
      expect(empty.unit, 'г');
      expect(empty.candidates, isEmpty);
    });
  });

  group('NormalizationResult.fromJson', () {
    test('пропускает не-Map элементы списка', () {
      final result = NormalizationResult.fromJson({
        'ingredients': [
          null,
          'строка',
          42,
          [],
          {'raw_name': 'мука', 'amount': 500, 'unit': 'г'},
          {'raw_name': 123, 'amount': '10'},
        ],
      });
      expect(result.ingredients, hasLength(2));
      expect(result.ingredients[0].rawName, 'мука');
      expect(result.ingredients[0].amount, 500);
      expect(result.ingredients[1].rawName, '');
      expect(result.ingredients[1].amount, 10);
    });

    test('отсутствующий или неверный список ingredients безопасен', () {
      expect(NormalizationResult.fromJson({}).ingredients, isEmpty);
      expect(
        NormalizationResult.fromJson({'ingredients': 'нет'}).ingredients,
        isEmpty,
      );
      expect(
        NormalizationResult.fromJson({'ingredients': 123}).ingredients,
        isEmpty,
      );
    });
  });

  group('ScannedRecipe.fromJson', () {
    test('читает корректные данные', () {
      final recipe = ScannedRecipe.fromJson({
        'name': ' Блины ',
        'category': 'Десерты',
        'yieldGrams': '300',
        'description': ' Смешать и жарить ',
        'ingredients': [
          {'name': 'Мука', 'nettoGrams': 200},
          {'name': 'Молоко', 'nettoGrams': '1,5'},
        ],
      });
      expect(recipe.name, 'Блины');
      expect(recipe.category, 'Десерты');
      expect(recipe.yieldGrams, 300);
      expect(recipe.description, 'Смешать и жарить');
      expect(recipe.ingredients, hasLength(2));
      expect(recipe.ingredients.first.name, 'Мука');
      expect(recipe.ingredients.last.nettoGrams, 1.5);
    });

    test('пропускает не-Map и безымянные ингредиенты', () {
      final recipe = ScannedRecipe.fromJson({
        'name': 'Суп',
        'category': '',
        'yieldGrams': null,
        'description': null,
        'ingredients': [
          null,
          'овощи',
          {'name': 42, 'nettoGrams': 100},
          {'name': '  ', 'nettoGrams': 50},
          {'name': 'Вода', 'nettoGrams': 'abc'},
        ],
      });
      expect(recipe.name, 'Суп');
      expect(recipe.category, kDefaultRecipeCategory);
      expect(recipe.yieldGrams, 0);
      expect(recipe.description, '');
      expect(recipe.ingredients, hasLength(1));
      expect(recipe.ingredients.single.name, 'Вода');
      expect(recipe.ingredients.single.nettoGrams, 0);
    });

    test('неожиданные типы и отсутствие полей безопасны', () {
      final empty = ScannedRecipe.fromJson({});
      expect(empty.name, '');
      expect(empty.category, kDefaultRecipeCategory);
      expect(empty.yieldGrams, 0);
      expect(empty.ingredients, isEmpty);
      expect(empty.description, '');

      final weird = ScannedRecipe.fromJson({
        'name': 1,
        'category': {'ru': 'Салаты'},
        'yieldGrams': true,
        'description': ['шаг'],
        'ingredients': {'name': 'Мука'},
      });
      expect(weird.name, '');
      expect(weird.category, kDefaultRecipeCategory);
      expect(weird.yieldGrams, 0);
      expect(weird.ingredients, isEmpty);
      expect(weird.description, '');
    });
  });
}
