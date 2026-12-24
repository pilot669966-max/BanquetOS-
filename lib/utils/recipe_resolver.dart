import '../models/product.dart';
import '../models/recipe.dart';

/// Максимальная глубина вложенности полуфабрикатов (уровней).
const int kMaxRecipeNestingDepth = 3;

/// Ингредиент, развёрнутый до базового продукта (нетто на 1 порцию).
class ResolvedRecipeIngredient {
  const ResolvedRecipeIngredient({
    required this.productId,
    required this.productName,
    required this.nettoGrams,
  });

  final String productId;
  final String productName;
  final double nettoGrams;
}

/// Рекурсивно разворачивает ингредиенты рецепта до базовых продуктов.
/// Полуфабрикаты умножаются на коэффициент закладки
/// `requiredSubRecipeGrams / subRecipe.outputWeightGrams` (выход, который
/// показывает UI: ручной `yieldGrams` или расчётный `finalOutputWeight`).
/// [depth] — текущий уровень вложенности (0 для самого блюда),
/// [visiting] — цепочка id для защиты от циклов.
List<ResolvedRecipeIngredient> resolveRecipeIngredients(
  Recipe recipe,
  Map<String, Recipe> recipes, {
  int depth = 0,
  Set<String> visiting = const {},
}) {
  final chain = {...visiting, recipe.id};
  final result = <ResolvedRecipeIngredient>[];
  for (final ing in recipe.ingredients) {
    final netto =
        ing.nettoGrams.isFinite && ing.nettoGrams > 0 ? ing.nettoGrams : 0.0;
    if (!ing.isSubRecipe) {
      final productId = ing.productId;
      if (productId == null || productId.isEmpty) continue;
      result.add(
        ResolvedRecipeIngredient(
          productId: productId,
          productName: ing.productName,
          nettoGrams: netto,
        ),
      );
      continue;
    }
    if (depth >= kMaxRecipeNestingDepth) continue;
    final subId = ing.subRecipeId!;
    if (chain.contains(subId)) continue;
    final sub = recipes[subId];
    if (sub == null) continue;
    final output = sub.outputWeightGrams;
    if (!output.isFinite || output <= 0) continue;
    final ratio = netto / output;
    if (!ratio.isFinite || ratio <= 0) continue;
    final nested = resolveRecipeIngredients(
      sub,
      recipes,
      depth: depth + 1,
      visiting: chain,
    );
    for (final item in nested) {
      result.add(
        ResolvedRecipeIngredient(
          productId: item.productId,
          productName: item.productName,
          nettoGrams: item.nettoGrams * ratio,
        ),
      );
    }
  }
  return result;
}

/// Себестоимость 1 порции рецепта по текущим ценам продуктов.
double recipeCostPerPortion(
  Recipe recipe,
  Map<String, Recipe> recipes,
  Map<String, Product> products,
  DateTime date,
) {
  var total = 0.0;
  for (final ing in resolveRecipeIngredients(recipe, recipes)) {
    final product = products[ing.productId];
    if (product == null) continue;
    final price = product.pricePerKgNettoFor(date);
    if (!price.isFinite) continue;
    total += price * ing.nettoGrams / 1000;
  }
  return total.isFinite ? total : 0;
}

/// КБЖУ на 1 порцию рецепта (с разворотом полуфабрикатов).
({double kcal, double protein, double fat, double carbs}) recipeKbjuPerPortion(
  Recipe recipe,
  Map<String, Recipe> recipes,
  Map<String, Product> products,
) {
  var kcal = 0.0, protein = 0.0, fat = 0.0, carbs = 0.0;
  for (final ing in resolveRecipeIngredients(recipe, recipes)) {
    final product = products[ing.productId];
    if (product == null) continue;
    final factor = ing.nettoGrams / 100;
    kcal += product.kcal * factor;
    protein += product.protein * factor;
    fat += product.fat * factor;
    carbs += product.carbs * factor;
  }
  return (
    kcal: kcal.isFinite ? kcal : 0,
    protein: protein.isFinite ? protein : 0,
    fat: fat.isFinite ? fat : 0,
    carbs: carbs.isFinite ? carbs : 0,
  );
}

/// Транзитивно ли [candidate] зависит от рецепта [recipeId].
bool recipeDependsOn(
  String recipeId,
  Recipe candidate,
  Map<String, Recipe> recipes, {
  Set<String> visiting = const {},
}) {
  final chain = {...visiting, candidate.id};
  for (final ing in candidate.ingredients) {
    if (!ing.isSubRecipe) continue;
    final subId = ing.subRecipeId!;
    if (subId == recipeId) return true;
    if (chain.contains(subId)) continue;
    final sub = recipes[subId];
    if (sub != null &&
        recipeDependsOn(recipeId, sub, recipes, visiting: chain)) {
      return true;
    }
  }
  return false;
}

/// Глубина вложенности рецепта: 0 — только продукты, 1 — содержит П/Ф и т. д.
int recipeNestingDepth(
  Recipe recipe,
  Map<String, Recipe> recipes, {
  Set<String> visiting = const {},
}) {
  final chain = {...visiting, recipe.id};
  var maxChild = -1;
  for (final ing in recipe.ingredients) {
    if (!ing.isSubRecipe) continue;
    final subId = ing.subRecipeId!;
    if (chain.contains(subId)) continue;
    final sub = recipes[subId];
    if (sub == null) continue;
    final depth = recipeNestingDepth(sub, recipes, visiting: chain);
    if (depth > maxChild) maxChild = depth;
  }
  return maxChild < 0 ? 0 : maxChild + 1;
}

/// Можно ли добавить [candidate] полуфабрикатом в [currentRecipe]:
/// без ссылки на себя, без циклов и с учётом лимита вложенности.
bool canAddSubRecipe({
  required Recipe? currentRecipe,
  required Recipe candidate,
  required Map<String, Recipe> recipes,
}) {
  if (currentRecipe != null) {
    if (candidate.id == currentRecipe.id) return false;
    if (recipeDependsOn(currentRecipe.id, candidate, recipes)) return false;
  }
  final depth = recipeNestingDepth(candidate, recipes);
  return 1 + depth <= kMaxRecipeNestingDepth;
}
