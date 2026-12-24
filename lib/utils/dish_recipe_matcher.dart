import '../models/recipe.dart';

const Set<String> _stopWords = {
  'с', 'со', 'и', 'в', 'во', 'на', 'из', 'по', 'для', 'под', 'от', 'до', 'к',
  'салат', 'суп', 'соус', 'торт', 'блюдо', 'порция', 'шт', 'кг', 'г',
};

/// Минимальный порог уверенности для нечёткой привязки рецепта.
const double _minFuzzyScore = 0.65;
const double _minTokenRatio = 0.75;

/// Окончания для простого отсечения изменяемых частей русских слов.
/// Длинные окончания идут первыми, чтобы не обрезать слово частично.
const List<String> _russianEndings = [
  'ными', 'ного', 'ному', 'ным', 'ном', 'ный', 'ний', 'ной', 'ная', 'ное',
  'ные', 'ную', 'иями', 'ями', 'ами', 'ого', 'его', 'ому', 'ему', 'ыми',
  'ими', 'ией',
  'иях', 'ах', 'ях', 'ов', 'ев', 'ей', 'ой', 'ий', 'ый', 'ая', 'яя', 'ое',
  'ее', 'ые', 'ие', 'ую', 'юю', 'ом', 'ем', 'ам', 'ям', 'ия', 'ии', 'ию',
  'ья', 'ье', 'ью', 'а', 'я', 'о', 'е', 'ы', 'и', 'у', 'ю', 'ь',
];

String _normalize(String raw) {
  return raw
      .toLowerCase()
      .replaceAll('ё', 'е')
      .replaceAll(RegExp(r'[^a-zа-я0-9\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

Set<String> _tokens(String normalized) {
  return normalized.split(' ').where((token) {
    if (token.length <= 1 || _stopWords.contains(token)) return false;
    // Формы вроде «салаты»/«супы» после стемминга тоже считаем стоп-словами.
    return !_stopWords.contains(_stem(token));
  }).toSet();
}

String _stem(String token) {
  // Короткие слова (2–3 буквы) не обрезаем — только точное совпадение.
  if (token.length <= 3) return token;
  for (final ending in _russianEndings) {
    if (token.endsWith(ending) && token.length - ending.length >= 3) {
      return token.substring(0, token.length - ending.length);
    }
  }
  return token;
}

double _tokenSimilarity(String a, String b) {
  if (a == b) return 1.0;
  if (_stem(a) == _stem(b)) return 0.9;
  // Производные формы (шоколад/шоколадный) — только для слов от 5 букв,
  // сравниваем уже основы, чтобы не склеивать короткие слова.
  final aStem = _stem(a);
  final bStem = _stem(b);
  if (aStem.length >= 5 && bStem.length >= 5) {
    final shorter = aStem.length < bStem.length ? aStem : bStem;
    final longer = aStem.length < bStem.length ? bStem : aStem;
    if (longer.startsWith(shorter) && longer.length - shorter.length <= 2) {
      return 0.75;
    }
  }
  return 0;
}

double _tokenRatio(Set<String> queryTokens, Set<String> recipeTokens) {
  final usedRecipeTokens = <String>{};
  var matchedWeight = 0.0;
  for (final queryToken in queryTokens) {
    String? bestToken;
    var bestWeight = 0.0;
    for (final recipeToken in recipeTokens) {
      if (usedRecipeTokens.contains(recipeToken)) continue;
      final weight = _tokenSimilarity(queryToken, recipeToken);
      if (weight > bestWeight) {
        bestWeight = weight;
        bestToken = recipeToken;
      }
    }
    if (bestToken != null) {
      usedRecipeTokens.add(bestToken);
      matchedWeight += bestWeight;
    }
  }
  if (matchedWeight == 0) return 0;
  // Учитываем покрытие и запроса, и рецепта с приоритетом запроса:
  // длинный запрос не должен привязываться к короткому рецепту по одному слову.
  final queryCoverage = matchedWeight / queryTokens.length;
  final recipeCoverage = matchedWeight / recipeTokens.length;
  return queryCoverage * 0.75 + recipeCoverage * 0.25;
}

bool _categoryMentioned(Set<String> queryTokens, Recipe recipe) {
  final categoryTokens = _tokens(_normalize(recipe.category));
  if (categoryTokens.isEmpty) return false;
  for (final categoryToken in categoryTokens) {
    for (final queryToken in queryTokens) {
      if (_tokenSimilarity(queryToken, categoryToken) >= 0.9) return true;
    }
  }
  return false;
}

double? _score(
  String queryNorm,
  Set<String> queryTokens,
  Recipe recipe,
) {
  final recipeNorm = _normalize(recipe.name);
  if (recipeNorm.isEmpty) return null;
  if (recipeNorm == queryNorm) return 1.0;

  final recipeTokens = _tokens(recipeNorm);
  if (queryTokens.isEmpty || recipeTokens.isEmpty) return null;

  final categoryBonus = _categoryMentioned(queryTokens, recipe) ? 0.05 : 0.0;

  // Содержимое названия сравниваем только по целым словам,
  // чтобы «уха» не привязывалась к «ухаживание».
  final entireQuery = ' $queryNorm ';
  final entireRecipe = ' $recipeNorm ';
  if (queryNorm.length >= 3 &&
      (entireQuery.contains(entireRecipe) ||
          entireRecipe.contains(entireQuery))) {
    final score = 0.9 + categoryBonus;
    return score > 0.95 ? 0.95 : score;
  }

  final ratio = _tokenRatio(queryTokens, recipeTokens);
  if (ratio < _minTokenRatio) return null;
  final baseScore = 0.8 * ratio;
  // Бонус категории влияет только на ранжирование, но не протаскивает слабое совпадение.
  if (baseScore < _minFuzzyScore) return null;
  final score = baseScore + categoryBonus;
  return score > 0.95 ? 0.95 : score;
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
