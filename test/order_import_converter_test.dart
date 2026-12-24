import 'package:chef_book/models/app_settings.dart';
import 'package:chef_book/models/banquet_order.dart';
import 'package:chef_book/models/order_import_draft.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/models/recipe.dart';
import 'package:chef_book/utils/order_import_converter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
      salePrice: 9,
    ),
  ];
  final settings = AppSettings(baseMarkupPercent: 250);

  test('note из ImportedDishDraft переносится в OrderDish и JSON', () {
    final draft = OrderImportDraft(
      customer: 'Иванов',
      guestCount: 8,
      eventDate: DateTime(2026, 12, 25),
      dishes: [
        ImportedDishDraft(
          id: 'd1',
          name: 'Салат Цезарь',
          note: '  без гренок  ',
        ),
        ImportedDishDraft(
          id: 'd2',
          name: 'Авторский лимонад',
          portions: 3,
          pricePerPortion: 5,
          yieldGrams: 250,
          note: 'подавать охлаждённым',
        ),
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

    expect(order.dishes, hasLength(2));
    expect(order.dishes.first.note, 'без гренок');
    expect(order.dishes.last.note, 'подавать охлаждённым');

    final restored = BanquetOrder.fromJson(order.toJson());
    expect(restored.dishes.first.note, 'без гренок');
    expect(restored.dishes.last.note, 'подавать охлаждённым');
  });

  test('пустой note безопасен, старый JSON без note читается как пустая строка', () {
    final draft = OrderImportDraft(
      guestCount: 2,
      dishes: [ImportedDishDraft(id: 'd1', name: 'Борщ')],
    );

    final order = buildOrderDraftFromImport(
      id: 'o2',
      draft: draft,
      recipes: recipes,
      products: products,
      settings: settings,
    );
    expect(order.dishes.single.note, '');

    final legacy = OrderDish.fromJson({
      'recipeId': 'r1',
      'dishName': 'Цезарь с курицей',
      'yieldGrams': 150,
      'portions': 2,
      'pricePerPortion': 9,
    });
    expect(legacy.note, '');
  });
}
