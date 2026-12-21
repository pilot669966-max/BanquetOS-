/// Порядок категорий продуктов для прохода по магазину.
int purchaseCategoryRank(String category) {
  final value = category.trim().toLowerCase();
  if (value.isEmpty) return 4;
  if (value.contains('овощ') || value.contains('фрукт')) return 0;
  if (value.contains('мяс') ||
      value.contains('рыб') ||
      value.contains('морепродукт') ||
      value.contains('птиц')) {
    return 1;
  }
  if (value.contains('молоч') ||
      value.contains('яйц') ||
      value.contains('сыр')) {
    return 2;
  }
  if (value.contains('бакал') ||
      value.contains('круп') ||
      value.contains('макарон') ||
      value.contains('мук') ||
      value.contains('специ') ||
      value.contains('зелень') ||
      value.contains('масл') ||
      value.contains('соус')) {
    return 3;
  }
  return 4;
}

/// Сначала по порядку прохода, затем по алфавиту внутри одного ранга.
int comparePurchaseCategories(String a, String b) {
  final rankCompare = purchaseCategoryRank(a).compareTo(purchaseCategoryRank(b));
  if (rankCompare != 0) return rankCompare;
  return a.toLowerCase().compareTo(b.toLowerCase());
}
