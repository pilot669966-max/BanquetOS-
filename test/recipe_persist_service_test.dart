import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/models/app_settings.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/models/recipe.dart';
import 'package:chef_book/services/recipe_persist_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeStore implements RecipePersistStore {
  _FakeStore({this.failSaveProducts = false});

  final bool failSaveProducts;
  final List<Recipe> recipes = [];
  final List<Product> products = [];
  final List<String> deletedRecipeIds = [];
  final List<String> deletedProductIds = [];
  final AppSettings settings = AppSettings();

  @override
  List<Recipe> getRecipes() => recipes;

  @override
  Product? findProductByName(String name) {
    final normalized = DatabaseService.normalizeName(name);
    for (final product in products) {
      if (DatabaseService.normalizeName(product.name) == normalized) {
        return product;
      }
    }
    return null;
  }

  @override
  AppSettings getSettings() => settings;

  @override
  Future<void> saveRecipe(Recipe recipe) async {
    recipes.add(recipe);
  }

  @override
  Future<void> saveProducts(List<Product> products) async {
    if (failSaveProducts) throw StateError('saveProducts failed');
    this.products.addAll(products);
  }

  @override
  Future<void> deleteRecipe(String id) async {
    deletedRecipeIds.add(id);
    recipes.removeWhere((recipe) => recipe.id == id);
  }

  @override
  Future<void> deleteProduct(String id) async {
    deletedProductIds.add(id);
    products.removeWhere((product) => product.id == id);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final db = DatabaseService.instance;

  setUpAll(() async {
    final dir =
        await Directory.systemTemp.createTemp('chefbook_recipe_persist_test');
    await db.init(path: dir.path);
  });

  setUp(() async {
    await db.clearAllData();
  });

  group('ключ дубля рецепта', () {
    test('не зависит от порядка, регистра и пробелов', () {
      final first = recipeContentKey(
        name: '  Борщ  Домашний ',
        ingredients: const [('Свёкла', 100), ('Капуста', 50.5)],
      );
      final second = recipeContentKey(
        name: 'борщ домашний',
        ingredients: const [('  КАПУСТА ', 50.5), ('свёкла', 100.0)],
      );

      expect(first, second);
    });

    test('учитывает название и нетто ингредиентов', () {
      final base = recipeContentKey(
        name: 'Борщ',
        ingredients: const [('Свёкла', 100)],
      );
      final otherName = recipeContentKey(
        name: 'Суп',
        ingredients: const [('Свёкла', 100)],
      );
      final otherGrams = recipeContentKey(
        name: 'Борщ',
        ingredients: const [('Свёкла', 120)],
      );

      expect(base, isNot(otherName));
      expect(base, isNot(otherGrams));
      expect(
        recipeKeyFrom(Recipe(
          id: 'r1',
          name: ' борщ ',
          ingredients: [
            RecipeIngredient(
              productId: 'p1',
              productName: ' СВЁКЛА ',
              nettoGrams: 100,
            ),
          ],
        )),
        base,
      );
    });
  });

  test('дубль по содержимому отклоняется до создания продуктов', () async {
    await db.saveRecipe(Recipe(
      id: 'existing',
      name: 'Борщ',
      ingredients: [
        RecipeIngredient(
          productId: 'ghost',
          productName: 'Секретный ингредиент',
          nettoGrams: 150,
        ),
      ],
    ));

    await expectLater(
      persistRecipeDraft(
        name: ' борщ ',
        ingredients: const [
          RecipeDraftIngredient(
            name: 'секретный   ингредиент',
            nettoGrams: 150,
          ),
        ],
      ),
      throwsA(isA<RecipeDuplicateException>()),
    );

    expect(db.getProducts(), isEmpty);
    expect(db.getRecipes(), hasLength(1));
  });

  test('создаёт отсутствующие продукты, воду исключает из закупки', () async {
    await db.saveProduct(Product(id: 'chicken', name: 'Курица', price: 10));
    await db.saveSettings(AppSettings(
      categoryMarkups: const {kDefaultRecipeCategory: 100},
    ));

    final created = await persistRecipeDraft(
      name: 'Суп',
      ingredients: const [
        RecipeDraftIngredient(name: 'Курица', nettoGrams: 200),
        RecipeDraftIngredient(name: 'Специя', nettoGrams: 5),
        RecipeDraftIngredient(name: 'Вода', nettoGrams: 100),
        RecipeDraftIngredient(name: 'Мука', nettoGrams: 50),
        RecipeDraftIngredient(name: '  мука ', nettoGrams: 30),
      ],
    );

    expect(created, 3);
    final products = db.getProducts();
    expect(products, hasLength(4));

    Product byName(String name) {
      final normalized = DatabaseService.normalizeName(name);
      return products.firstWhere(
        (product) => DatabaseService.normalizeName(product.name) == normalized,
      );
    }

    expect(byName('Специя').price, 0);
    expect(byName('Специя').isExcludedFromPurchase, isFalse);
    expect(byName('Вода').price, 0);
    expect(byName('Вода').isExcludedFromPurchase, isTrue);
    expect(byName('Мука').price, 0);

    final recipe = db.getRecipes().single;
    expect(recipe.name, 'Суп');
    expect(recipe.ingredients, hasLength(5));
    expect(recipe.ingredients.first.productId, 'chicken');
    final flourIds = recipe.ingredients
        .where((ingredient) =>
            DatabaseService.normalizeName(ingredient.productName) == 'мука')
        .map((ingredient) => ingredient.productId)
        .toSet();
    expect(flourIds, hasLength(1));
    expect(recipe.salePrice, 4.0);
    expect(recipe.yieldGrams, 385);
  });

  test('при ошибке сохранения откатывает рецепт и созданные продукты',
      () async {
    final store = _FakeStore(failSaveProducts: true);

    await expectLater(
      persistRecipeDraft(
        name: 'Новое блюдо',
        ingredients: const [
          RecipeDraftIngredient(name: 'Новый продукт', nettoGrams: 100),
        ],
        store: store,
      ),
      throwsA(isA<StateError>()),
    );

    expect(store.recipes, isEmpty);
    expect(store.products, isEmpty);
    expect(store.deletedRecipeIds, hasLength(1));
    expect(store.deletedProductIds, hasLength(1));
  });
}
