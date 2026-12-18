import '../data/database_service.dart';
import '../models/product.dart';
import '../models/scan_results.dart';

/// Результат маппинга ингредиента на продукт локальной БД.
class IngredientMapping {
  const IngredientMapping({
    this.product,
    this.needsClarification = false,
    this.candidates = const [],
  });

  /// Сопоставленный продукт (null — требуется уточнение).
  final Product? product;

  /// Требует уточнения пользователем.
  final bool needsClarification;

  /// Кандидаты из локального справочника (для быстрого выбора).
  final List<Product> candidates;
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

    // 2. Точное совпадение по canonical_name в локальном справочнике.
    final canonical = ing.canonicalName?.trim() ?? '';
    if (canonical.isNotEmpty) {
      final product = db.findProductByCanonicalName(canonical);
      if (product != null) {
        if (!homonym) await db.saveIngredientAlias(rawKey, product.id);
        return IngredientMapping(product: product);
      }
    }

    // 3. Омоним / не найдено / требует уточнения.
    return IngredientMapping(
      needsClarification: true,
      candidates: filterCandidates(ing.candidates),
    );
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
