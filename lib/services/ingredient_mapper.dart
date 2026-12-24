import '../data/database_service.dart';
import '../models/product.dart';
import '../models/scan_results.dart';
import '../utils/product_name_match.dart';

/// Результат маппинга ингредиента на продукт локальной БД.
class IngredientMapping {
  const IngredientMapping({
    this.product,
    this.needsClarification = false,
    this.candidates = const [],
    this.score,
  });

  /// Сопоставленный продукт (null — требуется уточнение).
  final Product? product;

  /// Требует уточнения пользователем.
  final bool needsClarification;

  /// Кандидаты из локального справочника (для быстрого выбора).
  final List<Product> candidates;

  /// Схожесть названия с лучшим найденным продуктом (0..1), если она есть.
  final double? score;
}

/// Сервис маппинга нормализованных ингредиентов на локальные продукты.
///
/// Порядок: 1) глобальный кэш алиасов (только однозначные синонимы) ->
/// 2) точное совпадение по canonical_name в справочнике ->
/// 3) пометка «требует уточнения».
class IngredientMapper {
  IngredientMapper._();

  static final IngredientMapper instance = IngredientMapper._();

  /// Слова-омонимы, которые ЗАПРЕЩЕНО сохранять в глобальный кэш автозамены:
  /// их привязка к product_id живёт только внутри конкретного рецепта.
  static const Set<String> _homonyms = {
    'масло',
    'мука',
    'сливки',
    'молоко',
  };

  bool _isHomonym(String normalizedRaw) => _homonyms.contains(normalizedRaw);

  /// Сопоставляет нормализованный ингредиент с продуктом.
  /// При успешном однозначном сопоставлении сохраняет алиас в глобальный кэш.
  Future<IngredientMapping> map(NormalizedIngredient ing) async {
    final db = DatabaseService.instance;
    final rawKey = DatabaseService.normalizeName(ing.rawName);
    final homonym = ing.isHomonym || _isHomonym(rawKey);

    // 1. Глобальный кэш алиасов (однозначные синонимы).
    if (!homonym) {
      final cachedId = db.getIngredientAlias(rawKey);
      if (cachedId != null) {
        final product = db.getProduct(cachedId);
        if (product != null) return IngredientMapping(product: product);
      }
    }

    // Нечёткое сопоставление по всей локальной базе продуктов считаем заранее,
    // чтобы fuzzy-кандидаты не терялись при точном поиске по канону.
    final canonical = ing.canonicalName?.trim() ?? '';
    final query = canonical.isNotEmpty ? canonical : ing.rawName;
    final matches = matchProductsByName(query, db.getProducts());
    final top = matches.isEmpty ? null : matches.first;
    final workerCandidates = filterCandidates(ing.candidates);

    // 2. Точное совпадение по canonical_name в локальном справочнике.
    // Принудительное уточнение от нормализатора важнее точного совпадения.
    if (canonical.isNotEmpty && !ing.needsClarification) {
      final product = db.findProductByCanonicalName(canonical);
      if (product != null) {
        if (!homonym) await db.saveIngredientAlias(rawKey, product.id);
        return IngredientMapping(product: product, score: 1);
      }
    }

    // 3. Автоматическая привязка по нечёткому совпадению.
    if (!ing.needsClarification &&
        top != null &&
        top.score >= kAutoMatchThreshold) {
      // Омонимы (масло/мука/сливки/молоко) не привязываем автоматически,
      // если это не полное совпадение названия.
      if (!homonym || top.score >= 0.999) {
        if (!homonym) {
          await db.saveIngredientAlias(rawKey, top.product.id);
        }
        return IngredientMapping(product: top.product, score: top.score);
      }
    }

    if (top != null && top.score >= kClarifyMatchThreshold) {
      return IngredientMapping(
        needsClarification: true,
        candidates: _mergeCandidates(matches, workerCandidates),
        score: top.score,
      );
    }

    // 4. Совпадений меньше порога: омоним/кандидаты воркера требуют
    // уточнения, иначе ингредиент станет новым продуктом «Прочее».
    if (ing.needsClarification ||
        homonym ||
        workerCandidates.isNotEmpty) {
      return IngredientMapping(
        needsClarification: true,
        candidates: workerCandidates,
        score: top?.score,
      );
    }
    return IngredientMapping(score: top?.score);
  }

  /// Объединяет fuzzy-кандидатов базы и кандидатов воркера без дублей по id.
  List<Product> _mergeCandidates(
    List<ProductNameMatch> matches,
    List<Product> workerCandidates,
  ) {
    final candidates = <Product>[
      for (final match in matches) match.product,
    ];
    for (final candidate in workerCandidates) {
      if (candidates.every((p) => p.id != candidate.id)) {
        candidates.add(candidate);
      }
    }
    return candidates;
  }

  /// Кандидаты от воркера, отфильтрованные по локальному справочнику.
  List<Product> filterCandidates(List<String> names) {
    final db = DatabaseService.instance;
    final result = <Product>[];
    for (final name in names) {
      final product = db.findProductByCanonicalName(name);
      if (product != null && result.every((p) => p.id != product.id)) {
        result.add(product);
      }
    }
    return result;
  }
}
