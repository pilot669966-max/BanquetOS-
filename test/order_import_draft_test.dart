import 'package:flutter_test/flutter_test.dart';
import 'package:chef_book/models/app_settings.dart';
import 'package:chef_book/models/banquet_order.dart';
import 'package:chef_book/models/order_import_draft.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/models/recipe.dart';
import 'package:chef_book/utils/dish_recipe_matcher.dart';
import 'package:chef_book/utils/order_import_converter.dart';

void main() {
  group('OrderImportDraft', () {
    test('устойчиво разбирает алиасы ключей, даты и битые блюда', () {
      final draft = OrderImportDraft.fromJson({
        'customer': '  Иванов  ',
        'guests': '40',
        'date': '22.12.2026',
        'comment': ' без орехов ',
        'source': 'photo',
        'dishes': [
          {'dishName': 'Салат Цезарь', 'quantity': '40', 'price': '12,5'},
          {'name': '', 'portions': 10},
          'битая строка',
          {'name': 'Чай', 'portions': -3, 'yieldGrams': 'abc'},
        ],
      });

      expect(draft.customer, 'Иванов');
      expect(draft.guestCount, 40);
      expect(draft.eventDate, DateTime(2026, 12, 22));
      expect(draft.comment, 'без орехов');
      expect(draft.source, OrderImportSource.photo);
      expect(draft.dishes, hasLength(2));
      expect(draft.dishes.first.name, 'Салат Цезарь');
      expect(draft.dishes.first.portions, 40);
      expect(draft.dishes.first.pricePerPortion, 12.5);
      expect(draft.dishes.first.id, isNotEmpty);
      expect(draft.dishes.last.portions, isNull);
      expect(draft.dishes.last.yieldGrams, isNull);
      expect(draft.warnings, isNotEmpty);
    });

    test('round-trip toJson/fromJson сохраняет поля', () {
      final draft = OrderImportDraft(
        customer: 'Петров',
        guestCount: 20,
        eventDate: DateTime(2027, 1, 5),
        comment: 'пожелания',
        source: OrderImportSource.excel,
        dishes: [
          ImportedDishDraft(
            id: 'd1',
            name: 'Борщ',
            recipeId: 'r1',
            portions: 20,
            pricePerPortion: 8,
            yieldGrams: 300,
            note: 'сметана',
          ),
        ],
        warnings: ['предупреждение'],
      );

      final restored = OrderImportDraft.fromJson(draft.toJson());
      expect(restored.customer, 'Петров');
      expect(restored.guestCount, 20);
      expect(restored.eventDate, DateTime(2027, 1, 5));
      expect(restored.source, OrderImportSource.excel);
      expect(restored.dishes.single.id, 'd1');
      expect(restored.dishes.single.recipeId, 'r1');
      expect(restored.dishes.single.portions, 20);
      expect(restored.dishes.single.pricePerPortion, 8);
      expect(restored.warnings, contains('предупреждение'));
    });

    test('нечисловые и отрицательные значения не бросают исключение', () {
      final draft = OrderImportDraft.fromJson({
        'guests': -5,
        'dishes': [
          {'name': 'Блюдо', 'portions': 'много', 'pricePerPortion': -1},
        ],
      });
      expect(draft.guestCount, isNull);
      expect(draft.dishes.single.portions, isNull);
      expect(draft.dishes.single.pricePerPortion, isNull);
      expect(draft.warnings, isNotEmpty);
    });
  });

  group('matchRecipeByName', () {
    final recipes = [
      Recipe(id: 'r1', name: 'Цезарь с курицей'),
      Recipe(id: 'r2', name: 'Салат Оливье'),
    ];

    test('точное и нечёткое совпадение', () {
      expect(matchRecipeByName('Салат Цезарь', recipes)?.id, 'r1');
      expect(matchRecipeByName('  салат   оливье ', recipes)?.id, 'r2');
    });

    test('разные блюда не склеиваются, пустое имя — null', () {
      expect(matchRecipeByName('Куриный суп', recipes), isNull);
      expect(matchRecipeByName('   ', recipes), isNull);
      expect(matchRecipeByName('Цезарь', const []), isNull);
    });
  });

  group('buildOrderDraftFromImport', () {
    final products = [
      Product(id: 'p1', name: 'Курица', price: 10, priceBase: PriceBase.perKg),
    ];
    final recipes = [
      Recipe(
        id: 'r1',
        name: 'Цезарь с курицей',
        category: 'Салаты',
        ingredients: [
          RecipeIngredient(productId: 'p1', productName: 'Курица', nettoGrams: 100),
        ],
        yieldGrams: 150,
        salePrice: 0,
      ),
      Recipe(
        id: 'r2',
        name: 'Борщ',
        category: 'Горячее',
        yieldGrams: 300,
        salePrice: 9,
      ),
    ];
    final settings = AppSettings(baseMarkupPercent: 250);

    test('сопоставленные блюда берут цену/выход из рецепта, порции — из гостей', () {
      final draft = OrderImportDraft(
        guestCount: 40,
        dishes: [
          ImportedDishDraft(name: 'Салат Цезарь'),
          ImportedDishDraft(name: 'Борщ', recipeId: 'r2', portions: 10),
        ],
      );
      final order = buildOrderDraftFromImport(
        id: 'o1',
        draft: draft,
        recipes: recipes,
        products: products,
        settings: settings,
        now: DateTime(2026, 12, 22),
      );

      expect(order.id, 'o1');
      expect(order.guestCount, 40);
      expect(order.status, OrderStatus.newOrder);
      expect(order.dishes, hasLength(2));

      final caesar = order.dishes.first;
      expect(caesar.recipeId, 'r1');
      expect(caesar.dishName, 'Цезарь с курицей');
      expect(caesar.portions, 40);
      expect(caesar.yieldGrams, 150);
      expect(caesar.pricePerPortion, closeTo(3.5, 0.001));

      final borscht = order.dishes.last;
      expect(borscht.recipeId, 'r2');
      expect(borscht.portions, 10);
      expect(borscht.yieldGrams, 300);
      expect(borscht.pricePerPortion, 9);
    });

    test('кастомное блюдо получает синтетический recipeId и цену из черновика', () {
      final draft = OrderImportDraft(
        guestCount: 10,
        dishes: [
          ImportedDishDraft(
            id: 'dish1',
            name: 'Авторский лимонад',
            pricePerPortion: 5,
            yieldGrams: 250,
          ),
        ],
      );
      final order = buildOrderDraftFromImport(
        id: 'o2',
        draft: draft,
        recipes: recipes,
        products: products,
        settings: settings,
      );

      final dish = order.dishes.single;
      expect(dish.recipeId, 'custom:dish1');
      expect(dish.dishName, 'Авторский лимонад');
      expect(dish.portions, 10);
      expect(dish.yieldGrams, 250);
      expect(dish.pricePerPortion, 5);

      final restored = BanquetOrder.fromJson(order.toJson());
      expect(restored.dishes.single.recipeId, 'custom:dish1');
      expect(restored.dishes.single.portions, 10);
      expect(restored.dishes.single.pricePerPortion, 5);
    });

    test('заданная цена >= 0 имеет приоритет, пустые имена пропускаются', () {
      final draft = OrderImportDraft(
        dishes: [
          ImportedDishDraft(name: 'Борщ', pricePerPortion: 0, portions: 2),
          ImportedDishDraft(name: '   '),
        ],
      );
      final order = buildOrderDraftFromImport(
        id: 'o3',
        draft: draft,
        recipes: recipes,
        products: products,
        settings: settings,
      );
      expect(order.dishes, hasLength(1));
      expect(order.dishes.single.pricePerPortion, 0);
      expect(order.dishes.single.portions, 2);
    });
  });
}
