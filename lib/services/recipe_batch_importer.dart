import '../data/database_service.dart';
import '../models/recipe.dart';
import '../models/scan_results.dart';
import 'gemini_service.dart';
import 'ingredient_mapper.dart';
import 'recipe_persist_service.dart';

/// Ошибка импорта распознанного рецепта с понятным пользователю текстом.
class RecipeImportException implements Exception {
  const RecipeImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Результат успешного импорта одного рецепта.
class RecipeImportResult {
  const RecipeImportResult({
    required this.recipeName,
    required this.createdProducts,
  });

  final String recipeName;

  /// Число созданных отсутствующих продуктов (со статусом «Не указана цена»).
  final int createdProducts;

  /// Псевдоним числа созданных продуктов для вызывающего кода.
  int get added => createdProducts;
}

/// Импорт одного распознанного рецепта: нормализация ингредиентов, локальный
/// маппинг на продукты и сохранение через [persistRecipeDraft].
///
/// Дубль по содержимому не считается успешным импортом: пробрасывается
/// [RecipeDuplicateException], чтобы вызывающая сторона пропустила файл.
class RecipeBatchImporter {
  const RecipeBatchImporter();

  Future<RecipeImportResult> importRecipe(ScannedRecipe scanned) async {
    final name = scanned.name.trim();
    if (name.isEmpty) {
      throw const RecipeImportException(
        'Не удалось распознать название рецепта.',
      );
    }
    final valid = [
      for (final ing in scanned.ingredients)
        if (ing.name.trim().isNotEmpty) ing,
    ];
    if (valid.isEmpty) {
      throw const RecipeImportException(
        'Не удалось распознать ингредиенты рецепта.',
      );
    }

    final drafts = await _buildDrafts(valid, scanned.description);
    final createdProducts = await persistRecipeDraft(
      name: name,
      category: _resolveCategory(scanned.category),
      description: scanned.description.trim(),
      yieldGrams: scanned.yieldGrams > 0 ? scanned.yieldGrams : null,
      ingredients: drafts,
    );
    return RecipeImportResult(
      recipeName: name,
      createdProducts: createdProducts,
    );
  }

  /// Собирает черновики ингредиентов: сначала нормализация через воркер,
  /// при её сбое — локальное сопоставление по исходным названиям.
  Future<List<RecipeDraftIngredient>> _buildDrafts(
    List<ScannedIngredient> ingredients,
    String description,
  ) async {
    try {
      return await _buildNormalizedDrafts(ingredients, description);
    } catch (_) {
      // Нормализатор недоступен — сопоставляем исходные названия локально.
      return _buildLocalDrafts(ingredients);
    }
  }

  Future<List<RecipeDraftIngredient>> _buildNormalizedDrafts(
    List<ScannedIngredient> ingredients,
    String description,
  ) async {
    final normalized = await GeminiService.instance.normalizeIngredients(
      [
        for (final ing in ingredients)
          NormalizationInput(
            rawName: ing.name.trim(),
            amount: ing.nettoGrams,
            unit: 'г',
          ),
      ],
      steps: description,
    );
    final mapper = IngredientMapper.instance;
    final drafts = <RecipeDraftIngredient>[];
    for (var i = 0; i < ingredients.length; i++) {
      final ing = ingredients[i];
      // При неполном ответе нормализатора остаток сопоставляем по сырому имени.
      final norm = i < normalized.ingredients.length
          ? normalized.ingredients[i]
          : NormalizedIngredient(rawName: ing.name.trim());
      final mapping = await mapper.map(norm);
      final rawName = norm.rawName.trim().isNotEmpty
          ? norm.rawName.trim()
          : ing.name.trim();
      drafts.add(RecipeDraftIngredient(
        name: mapping.product?.name ?? ing.name.trim(),
        nettoGrams: ing.nettoGrams,
        product: mapping.product,
        rawName: rawName,
        needsClarification: mapping.needsClarification,
        candidates: mapping.candidates.isNotEmpty
            ? [for (final p in mapping.candidates) p.name]
            : norm.candidates,
      ));
    }
    return drafts;
  }

  Future<List<RecipeDraftIngredient>> _buildLocalDrafts(
    List<ScannedIngredient> ingredients,
  ) async {
    final mapper = IngredientMapper.instance;
    final drafts = <RecipeDraftIngredient>[];
    for (final ing in ingredients) {
      final rawName = ing.name.trim();
      final mapping = await mapper.map(NormalizedIngredient(rawName: rawName));
      drafts.add(RecipeDraftIngredient(
        name: mapping.product?.name ?? rawName,
        nettoGrams: ing.nettoGrams,
        product: mapping.product,
        rawName: rawName,
        needsClarification: mapping.needsClarification,
        candidates: [for (final p in mapping.candidates) p.name],
      ));
    }
    return drafts;
  }

  String _resolveCategory(String raw) {
    final categories = DatabaseService.instance.getSettings().recipeCategories;
    if (categories.contains(raw)) return raw;
    return categories.isNotEmpty ? categories.first : kDefaultRecipeCategory;
  }
}
