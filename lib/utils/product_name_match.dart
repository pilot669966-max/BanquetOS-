import 'dart:math' as math;

import '../models/product.dart';

/// Порог автоматической привязки распознанного ингредиента к продукту базы.
const double kAutoMatchThreshold = 0.85;

/// Нижний порог, начиная с которого совпадение предлагается уточнить.
const double kClarifyMatchThreshold = 0.50;

/// Результат нечёткого сопоставления названия с продуктом справочника.
class ProductNameMatch {
  const ProductNameMatch({required this.product, required this.score});

  final Product product;

  /// Схожесть названий в диапазоне 0..1.
  final double score;
}

/// Нормализация названия для нечёткого сопоставления: нижний регистр,
/// ё→е, удаление пунктуации и лишних пробелов.
String normalizeProductMatch(String value) {
  final cleaned = value
      .toLowerCase()
      .replaceAll('ё', 'е')
      .replaceAll(RegExp(r'[^a-zа-я0-9]+'), ' ')
      .trim();
  return cleaned.replaceAll(RegExp(r'\s+'), ' ');
}

/// Простые русские окончания для базового стемминга (от длинных к коротким).
const List<String> _endings = [
  'иями', 'ями', 'ами', 'ого', 'его', 'ому', 'ему', 'ыми', 'ими',
  'ая', 'яя', 'ое', 'ее', 'ые', 'ие', 'ый', 'ий', 'ой', 'ую', 'юю',
  'ам', 'ям', 'ах', 'ях', 'ом', 'ем', 'ов', 'ев', 'ей', 'ию', 'ия', 'ии',
  'а', 'я', 'у', 'ю', 'ы', 'и', 'е', 'о', 'ь', 'й',
];

/// Стемминг одного токена: отрезает типовое окончание, оставляя корень
/// не короче 3 символов.
String _stemToken(String token) {
  for (final ending in _endings) {
    if (token.length - ending.length >= 3 && token.endsWith(ending)) {
      return token.substring(0, token.length - ending.length);
    }
  }
  return token;
}

List<String> _stems(String normalized) => normalized.isEmpty
    ? const []
    : normalized.split(' ').map(_stemToken).toSet().toList();

bool _stemsMatch(String a, String b) {
  if (a == b) return true;
  if (a.length < 3 || b.length < 3) return false;
  return a.startsWith(b) || b.startsWith(a);
}

double _levenshteinRatio(String a, String b) {
  final maxLen = math.max(a.length, b.length);
  if (maxLen == 0) return 1;
  final prev = List<int>.generate(b.length + 1, (i) => i);
  final curr = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    curr[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      curr[j] = math.min(
        math.min(curr[j - 1] + 1, prev[j] + 1),
        prev[j - 1] + cost,
      );
    }
    prev.setAll(0, curr);
  }
  return 1 - prev[b.length] / maxLen;
}

/// Схожесть двух названий продуктов (0..1): расстояние Левенштейна,
/// перекрытие корней токенов и вхождение корня одного названия в другое.
double productNameSimilarity(String a, String b) {
  final na = normalizeProductMatch(a);
  final nb = normalizeProductMatch(b);
  if (na.isEmpty || nb.isEmpty) return 0;
  if (na == nb) return 1;

  final ta = _stems(na);
  final tb = _stems(nb);

  // Одинаковый набор корней независимо от порядка слов («филе куриное»).
  if (ta.length == tb.length &&
      ta.every((t) => tb.any((other) => _stemsMatch(t, other)))) {
    return 1;
  }

  // Все корни короткого названия содержатся в длинном
  // («лук» → «лук репчатый», «свинина» → «свинина окорок»).
  final shorter = ta.length <= tb.length ? ta : tb;
  final longer = ta.length <= tb.length ? tb : ta;
  if (shorter.isNotEmpty &&
      shorter.every((t) => longer.any((other) => _stemsMatch(t, other)))) {
    final ratio = shorter.length / longer.length;
    return (0.86 + 0.10 * ratio).clamp(0.0, 1.0).toDouble();
  }

  var matched = 0;
  for (final token in ta) {
    if (tb.any((other) => _stemsMatch(token, other))) matched++;
  }
  final dice = 2 * matched / (ta.length + tb.length);
  final score = math.max(_levenshteinRatio(na, nb), dice * 0.95);
  return score.clamp(0.0, 1.0).toDouble();
}

/// Топ-[limit] продуктов базы, похожих на [name] не меньше нижнего порога.
List<ProductNameMatch> matchProductsByName(
  String name,
  List<Product> products, {
  int limit = 3,
}) {
  if (normalizeProductMatch(name).isEmpty) return const [];
  final matches = <ProductNameMatch>[];
  for (final product in products) {
    final score = productNameSimilarity(name, product.name);
    if (score >= kClarifyMatchThreshold) {
      matches.add(ProductNameMatch(product: product, score: score));
    }
  }
  matches.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    return a.product.name.toLowerCase().compareTo(b.product.name.toLowerCase());
  });
  return matches.length > limit ? matches.sublist(0, limit) : matches;
}
