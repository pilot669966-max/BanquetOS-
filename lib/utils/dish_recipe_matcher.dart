import '../models/recipe.dart';

const Set<String> _stopWords = {
  'с', 'со', 'и', 'в', 'во', 'на', 'из', 'по', 'для', 'под', 'от', 'до', 'к',
  'салат', 'суп', 'соус', 'торт', 'блюдо', 'порция', 'шт', 'кг', 'г',
};

String _normalize(String raw) {
  return raw
      .toLowerCase()
      .replaceAll('ё', 'е')
      .replaceAll(RegExp(r'[^a-zа-я0-9\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

Set<String> _tokens(String normalized) {
  return normalized
      .split(' ')
      .where((token) => token.length > 1 && !_stopWords.contains(token))
      .toSet();
}

double? _score(String queryNorm, Set<String> queryTokens, Recipe recipe) {
  final recipeNorm = _normalize(recipe.name);
  if (recipeNorm.isEmpty) return null;
  if (recipeNorm == queryNorm) return 1.0;

  if (queryNorm.length >= 3 &&
      (queryNorm.contains(recipeNorm) || recipeNorm.contains(queryNorm))) {
    return 0.9;
  }

  final recipeTokens = _tokens(recipeNorm);
  if (queryTokens.isEmpty || recipeTokens.isEmpty) return null;
  var shared = 0;
  for (final token in queryTokens) {
    if (recipeTokens.contains(token)) shared++;
  }
  if (shared == 0) return null;
  final minLength = queryTokens.length < recipeTokens.length
      ? queryTokens.length
      : recipeTokens.length;
  final ratio = shared / minLength;
  return ratio >= 0.6 ? 0.8 * ratio : null;
}

/// Подбирает рецепт по названию блюда из свободного текста.
Recipe? matchRecipeByName(String rawName, Iterable<Recipe> recipes) {
  final queryNorm = _normalize(rawName);
  if (queryNorm.isEmpty) return null;
  final queryTokens = _tokens(queryNorm);

  Recipe? best;
  double bestScore = -1;
  for (final recipe in recipes) {
    final score = _score(queryNorm, queryTokens, recipe);
    if (score == null) continue;
    if (score > bestScore) {
      best = recipe;
      bestScore = score;
    }
  }
  return best;
}
