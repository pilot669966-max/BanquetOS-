import '../models/product.dart';
import 'product_name_match.dart';

/// Минимальная схожесть для автоматического объединения продуктов по fuzzy.
const double kFuzzyProductMergeThreshold = kAutoMatchThreshold;

/// Минимальный отрыв лучшего fuzzy-кандидата от второго, иначе — неоднозначно.
const double kFuzzyProductMergeMargin = 0.05;

/// Причина, по которой продукт был сопоставлен с существующей записью.
enum ProductIdentityKind {
  exactName,
  canonicalName,
  fuzzy,
}

/// Результат поиска продукта по единому каскаду идентичности.
class ProductIdentityMatch {
  const ProductIdentityMatch({
    required this.product,
    required this.score,
    required this.kind,
  });

  final Product product;
  final double score;
  final ProductIdentityKind kind;
}

/// Точная нормализация названия продукта: регистр, ё→е, пробелы.
/// Цена в ключ идентичности не входит.
String normalizeProductDedupeName(String name) => name
    .toLowerCase()
    .replaceAll('ё', 'е')
    .trim()
    .replaceAll(RegExp(r'\s+'), ' ');

/// Шумовые эпитеты состояния, которые очищаются при каноническом сравнении.
const Set<String> _noiseEpithets = {
  'сырой', 'сырая', 'сырое', 'сырые',
  'вареный', 'вареная', 'вареное', 'вареные',
  'варёный', 'варёная', 'варёное', 'варёные',
  'свежий', 'свежая', 'свежее', 'свежие',
  'просеянный', 'просеянная', 'просеянное', 'просеянные',
  'охлажденный', 'охлажденная', 'охлажденное', 'охлажденные',
  'охлаждённый', 'охлаждённая', 'охлаждённое', 'охлаждённые',
  'крупный', 'крупная', 'крупное', 'крупные',
  'очищенный', 'очищенная', 'очищенное', 'очищенные',
};

/// Каноническая нормализация: регистр, ё→е, снятие скобочных уточнений
/// «(охлажд.)», пунктуации и шумовых эпитетов состояния.
String normalizeProductCanonicalName(String name) {
  var text = name.toLowerCase().replaceAll('ё', 'е').trim();
  text = text.replaceAll(RegExp(r'\([^)]*\)'), ' ');
  text = text.replaceAll(RegExp(r'[^a-zа-я0-9]+'), ' ');
  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final words = text.split(' ').where((w) => !_noiseEpithets.contains(w));
  return words.join(' ').trim();
}

/// Единый каскад идентичности продукта:
/// точное имя → каноническое имя → fuzzy (только `score >= 0.85`
/// и однозначный отрыв от второго кандидата).
ProductIdentityMatch? findProductByIdentity(
  String name,
  Iterable<Product> products,
) {
  final list = products.toList(growable: false);
  final exactKey = normalizeProductDedupeName(name);
  if (exactKey.isEmpty) return null;

  // 1. Точное совпадение нормализованного имени.
  for (final product in list) {
    if (normalizeProductDedupeName(product.name) == exactKey) {
      return ProductIdentityMatch(
        product: product,
        score: 1,
        kind: ProductIdentityKind.exactName,
      );
    }
  }

  // 2. Совпадение канонических имён (пунктуация, скобки, эпитеты).
  final canonicalKey = normalizeProductCanonicalName(name);
  if (canonicalKey.isNotEmpty) {
    for (final product in list) {
      if (normalizeProductCanonicalName(product.name) == canonicalKey) {
        return ProductIdentityMatch(
          product: product,
          score: 1,
          kind: ProductIdentityKind.canonicalName,
        );
      }
    }
  }

  // 3. Fuzzy-совпадение только при высоком score и явном лидере.
  final matches = matchProductsByName(name, list, limit: 3);
  if (matches.isEmpty) return null;
  final best = matches.first;
  if (best.score < kFuzzyProductMergeThreshold) return null;
  if (matches.length > 1 &&
      best.score - matches[1].score < kFuzzyProductMergeMargin) {
    return null;
  }
  return ProductIdentityMatch(
    product: best.product,
    score: best.score,
    kind: ProductIdentityKind.fuzzy,
  );
}

/// Обновляет цену существующего продукта, не затирая её нулём/NaN.
/// Ручные брутто/нетто и id не меняются.
Product applyIncomingProductPrice(
  Product existing, {
  double? price,
  PriceBase? priceBase,
}) {
  final hasValidPrice = price != null && price.isFinite && price > 0;
  if (!hasValidPrice) return existing;
  return existing.copyWith(
    price: price,
    priceBase: priceBase ?? existing.priceBase,
  );
}

/// Группы потенциальных дублей среди продуктов для операции слияния.
/// Внутри группы первая запись — предлагаемая основная.
List<List<Product>> findDuplicateProductGroups(Iterable<Product> products) {
  final list = products.toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  final groups = <List<Product>>[];
  final used = <String>{};

  // Точные и канонические совпадения.
  final byCanonical = <String, List<Product>>{};
  for (final product in list) {
    final exact = normalizeProductDedupeName(product.name);
    final canonical = normalizeProductCanonicalName(product.name);
    final key = canonical.isNotEmpty ? canonical : exact;
    if (key.isEmpty) continue;
    byCanonical.putIfAbsent(key, () => []).add(product);
  }
  for (final group in byCanonical.values) {
    if (group.length > 1) {
      groups.add(group);
      for (final product in group) {
        used.add(product.id);
      }
    }
  }

  // Fuzzy-пары с высоким score: присоединяем к существующей группе,
  // если продукт похож на любого её участника.
  final fuzzyThreshold = kFuzzyProductMergeThreshold;
  for (final product in list) {
    if (used.contains(product.id)) continue;
    List<Product>? target;
    for (final group in groups) {
      for (final member in group) {
        if (productNameSimilarity(product.name, member.name) >= fuzzyThreshold) {
          target = group;
          break;
        }
      }
      if (target != null) break;
    }
    if (target != null) {
      target.add(product);
      used.add(product.id);
      continue;
    }
    List<Product>? newGroup;
    for (final other in list) {
      if (identical(other, product) || used.contains(other.id)) continue;
      if (productNameSimilarity(product.name, other.name) >= fuzzyThreshold) {
        newGroup ??= [product];
        newGroup.add(other);
        used.add(other.id);
      }
    }
    if (newGroup != null) {
      used.add(product.id);
      groups.add(newGroup);
    }
  }

  return groups;
}
