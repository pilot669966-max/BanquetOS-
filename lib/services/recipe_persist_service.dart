import '../data/database_service.dart';
import '../models/app_settings.dart';
import '../models/product.dart';
import '../models/recipe.dart';
import '../utils/formatters.dart';
import '../utils/product_purchase_flags.dart';

/// Ингредиент-черновик для сохранения рецепта.
/// [product] — уже сопоставленный продукт базы (если есть); при null сервис
/// ищет продукт по названию и создаёт новый при отсутствии.
class RecipeDraftIngredient {
  const RecipeDraftIngredient({
    required this.name,
    required this.nettoGrams,
    this.product,
    this.rawName,
    this.needsClarification = false,
    this.candidates = const [],
  });

  final String name;
  final double nettoGrams;
  final Product? product;
  final String? rawName;
  final bool needsClarification;
  final List<String> candidates;
}

/// Рецепт с таким же содержимым уже есть в базе — сохранять не нужно.
class RecipeDuplicateException implements Exception {
  const RecipeDuplicateException();

  @override
  String toString() => 'Такой рецепт уже есть в базе';
}

/// Операции хранилища, необходимые для сохранения рецепта.
/// Позволяет подменять БД в тестах (например, для проверки отката).
abstract class RecipePersistStore {
  List<Recipe> getRecipes();
  Product? findProductByName(String name);
  AppSettings getSettings();
  Future<void> saveRecipe(Recipe recipe);
  Future<void> saveProducts(List<Product> products);
  Future<void> deleteRecipe(String id);
  Future<void> deleteProduct(String id);
}

class _DatabaseRecipePersistStore implements RecipePersistStore {
  _DatabaseRecipePersistStore(this._db);

  final DatabaseService _db;

  @override
  List<Recipe> getRecipes() => _db.getRecipes();

  @override
  Product? findProductByName(String name) => _db.findProductByName(name);

  @override
  AppSettings getSettings() => _db.getSettings();

  @override
  Future<void> saveRecipe(Recipe recipe) => _db.saveRecipe(recipe);

  @override
  Future<void> saveProducts(List<Product> products) => _db.saveProducts(products);

  @override
  Future<void> deleteRecipe(String id) => _db.deleteRecipe(id);

  @override
  Future<void> deleteProduct(String id) => _db.deleteProduct(id);
}

String _normalizeKeyPart(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

double _finiteGrams(double value) => value.isFinite ? value : 0.0;

/// Ключ содержимого рецепта для дедупликации: название + состав ингредиентов
/// (название и нетто), без учёта порядка строк и мелких расхождений веса.
String recipeContentKey({
  required String name,
  required Iterable<(String, double)> ingredients,
}) {
  final parts = ingredients.map((entry) {
    final grams = _finiteGrams(entry.$2);
    return '${_normalizeKeyPart(entry.$1)}:${grams.toStringAsFixed(1)}';
  }).toList()
    ..sort();
  return '${_normalizeKeyPart(name)}|${parts.join(',')}';
}

String recipeKeyFrom(Recipe recipe) => recipeContentKey(
      name: recipe.name,
      ingredients: [
        for (final ing in recipe.ingredients) (ing.productName, ing.nettoGrams),
      ],
    );

/// Сохраняет рецепт по черновику ингредиентов.
///
/// Возвращает число созданных продуктов. Дубль по содержимому отклоняется
/// до создания продуктов через [RecipeDuplicateException]. Отсутствующие
/// продукты создаются с ценой 0 (вода исключается из закупки), новые продукты
/// дедуплицируются внутри сохранения. Себестоимость и цена продажи считаются
/// по марже категории из настроек. При сбое откатывает рецепт и созданные
/// продукты и пробрасывает исключение.
Future<int> persistRecipeDraft({
  required String name,
  String category = kDefaultRecipeCategory,
  String description = '',
  double? yieldGrams,
  required List<RecipeDraftIngredient> ingredients,
  RecipePersistStore? store,
}) async {
  final db = store ?? _DatabaseRecipePersistStore(DatabaseService.instance);
  final recipeName = name.trim();
  final valid = [
    for (final draft in ingredients)
      if (draft.name.trim().isNotEmpty) draft,
  ];

  Product? resolve(RecipeDraftIngredient draft) =>
      draft.product ?? db.findProductByName(draft.name);

  // Проверка дубля по содержимому до создания продуктов и записи рецепта.
  final contentKey = recipeContentKey(
    name: recipeName,
    ingredients: [
      for (final draft in valid)
        (
          resolve(draft)?.name ?? draft.name.trim(),
          _finiteGrams(draft.nettoGrams),
        ),
    ],
  );
  if (db.getRecipes().any((recipe) => recipeKeyFrom(recipe) == contentKey)) {
    throw const RecipeDuplicateException();
  }

  final newProducts = <Product>[];
  final pendingByName = <String, Product>{};
  final usedIds = <String>{};
  String uniqueId() {
    var id = newId();
    var suffix = 1;
    while (!usedIds.add(id)) {
      id = '${newId()}_${suffix++}';
    }
    return id;
  }

  var created = 0;
  var recipeSaved = false;
  var recipeId = '';
  try {
    final recipeIngredients = <RecipeIngredient>[];
    var cost = 0.0;
    for (final draft in valid) {
      final ingredientName = draft.name.trim();
      final grams = _finiteGrams(draft.nettoGrams);
      var product = resolve(draft);
      if (product == null) {
        final key = DatabaseService.normalizeName(ingredientName);
        product = pendingByName[key];
        if (product == null) {
          // Новый продукт создаётся со статусом «Не указана цена».
          // Вода сразу помечается как базовый расходник (вне списка закупки).
          product = Product(
            id: uniqueId(),
            name: ingredientName,
            price: 0,
            isExcludedFromPurchase: isWaterProductName(ingredientName),
          );
          pendingByName[key] = product;
          newProducts.add(product);
          created++;
        }
      } else if (grams > 0) {
        final pricePerKg = product.pricePerKgNetto;
        if (pricePerKg.isFinite && pricePerKg > 0) {
          cost += pricePerKg * grams / 1000;
        }
      }
      recipeIngredients.add(RecipeIngredient(
        productId: product.id,
        productName: product.name,
        nettoGrams: grams,
        rawName: draft.rawName ?? ingredientName,
        needsClarification: draft.needsClarification,
        candidates: draft.candidates,
      ));
    }

    final settings = db.getSettings();
    final markup = settings.markupFor(category);
    final sale = cost * (1 + markup / 100);
    final salePrice = sale.isFinite ? (sale * 100).roundToDouble() / 100 : 0.0;
    final totalNetto =
        recipeIngredients.fold<double>(0, (sum, ing) => sum + ing.nettoGrams);
    final resolvedYield =
        yieldGrams != null && yieldGrams.isFinite ? yieldGrams : totalNetto;

    recipeId = uniqueId();
    await db.saveRecipe(Recipe(
      id: recipeId,
      name: recipeName,
      category: category,
      ingredients: recipeIngredients,
      yieldGrams: resolvedYield,
      salePrice: salePrice,
      description: description.trim(),
    ));
    recipeSaved = true;
    // Новые продукты сохраняем пакетно после рецепта; при сбое откатываем оба.
    await db.saveProducts(newProducts);
    return created;
  } catch (_) {
    if (recipeSaved) {
      try {
        await db.deleteRecipe(recipeId);
      } catch (_) {}
    }
    for (final product in newProducts) {
      try {
        await db.deleteProduct(product.id);
      } catch (_) {}
    }
    rethrow;
  }
}
