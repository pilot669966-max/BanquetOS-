import 'recipe.dart';

/// Настройки приложения: калькулятор маржи, синхронизация (SPEC.md, экран 4).
class AppSettings {
  AppSettings({
    this.baseMarkupPercent = 250,
    Map<String, double>? categoryMarkups,
    List<String>? recipeCategories,
    List<String>? productCategories,
    this.autoRecalcPrices = true,
    this.syncEnabled = false,
    this.lastSyncAt,
    this.updatedAt,
  })  : categoryMarkups = categoryMarkups ?? {},
        recipeCategories = recipeCategories == null
            ? List.of(kDefaultRecipeCategories)
            : _sanitizeCategories(recipeCategories, kDefaultRecipeCategories),
        productCategories = productCategories == null
            ? List.of(kDefaultProductCategories)
            : _sanitizeCategories(productCategories, kDefaultProductCategories);

  /// Стандартные категории продуктов (последняя — «Прочее»).
  static const List<String> kDefaultProductCategories = [
    'Мясо и птица',
    'Рыба и морепродукты',
    'Овощи и фрукты',
    'Молочные продукты',
    'Бакалея и крупы',
    'Масла и соусы',
    'Специи и зелень',
    'Прочее',
  ];

  /// Базовый процент наценки (%), например 250%.
  double baseMarkupPercent;

  /// Индивидуальные проценты наценки по категориям блюд.
  Map<String, double> categoryMarkups;

  /// Редактируемый список категорий блюд.
  List<String> recipeCategories;

  /// Редактируемый список категорий продуктов.
  List<String> productCategories;

  static List<String> _sanitizeCategories(
    Iterable<dynamic>? raw,
    List<String> fallback,
  ) {
    final result = <String>[];
    if (raw != null) {
      for (final item in raw) {
        if (item is! String) continue;
        final value = item.trim();
        if (value.isEmpty) continue;
        final lower = value.toLowerCase();
        if (result.any((e) => e.toLowerCase() == lower)) continue;
        result.add(value);
      }
    }
    return result.isEmpty ? List.of(fallback) : result;
  }

  /// Автоматически пересчитывать продажные цены во всех рецептах
  /// при изменении наценки.
  bool autoRecalcPrices;

  /// Облачная синхронизация включена.
  bool syncEnabled;

  /// Время последней успешной синхронизации.
  DateTime? lastSyncAt;

  /// Время последнего пользовательского изменения настроек (для слияния).
  DateTime? updatedAt;

  /// Наценка (%) для категории: индивидуальная или базовая.
  double markupFor(String category) {
    final value = categoryMarkups[category] ?? baseMarkupPercent;
    return value.isFinite ? value : 0;
  }

  /// Продажная цена (BYN) из себестоимости и наценки (%).
  double salePriceFromCost(double cost, {String? category}) {
    final markup = category == null
        ? (baseMarkupPercent.isFinite ? baseMarkupPercent : 0.0)
        : markupFor(category);
    final safeCost = cost.isFinite ? cost : 0.0;
    final sale = safeCost * (1 + markup / 100);
    return sale.isFinite ? sale : 0;
  }

  /// Чистая маржа (BYN) = продажная цена - себестоимость.
  double marginFromCost(double cost, {String? category}) =>
      salePriceFromCost(cost, category: category) - cost;

  /// Food-cost (%) = себестоимость / продажная цена * 100.
  double foodCostPercent(double cost, {String? category}) {
    final sale = salePriceFromCost(cost, category: category);
    if (!sale.isFinite || sale <= 0) return 0;
    final safeCost = cost.isFinite ? cost : 0.0;
    final value = safeCost / sale * 100;
    return value.isFinite ? value : 0;
  }

  AppSettings copyWith({
    double? baseMarkupPercent,
    Map<String, double>? categoryMarkups,
    List<String>? recipeCategories,
    List<String>? productCategories,
    bool? autoRecalcPrices,
    bool? syncEnabled,
    DateTime? lastSyncAt,
    DateTime? updatedAt,
  }) {
    return AppSettings(
      baseMarkupPercent: baseMarkupPercent ?? this.baseMarkupPercent,
      categoryMarkups: categoryMarkups ?? this.categoryMarkups,
      recipeCategories: recipeCategories ?? this.recipeCategories,
      productCategories: productCategories ?? this.productCategories,
      autoRecalcPrices: autoRecalcPrices ?? this.autoRecalcPrices,
      syncEnabled: syncEnabled ?? this.syncEnabled,
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'baseMarkupPercent': baseMarkupPercent,
        'categoryMarkups':
            categoryMarkups.map((key, value) => MapEntry(key, value)),
        'recipeCategories': recipeCategories,
        'productCategories': productCategories,
        'autoRecalcPrices': autoRecalcPrices,
        'syncEnabled': syncEnabled,
        'lastSyncAt': lastSyncAt?.toIso8601String(),
        'updatedAt': updatedAt?.toIso8601String(),
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final rawMarkups = json['categoryMarkups'];
    final markups = <String, double>{};
    if (rawMarkups is Map) {
      rawMarkups.forEach((key, value) {
        if (value is num) {
          markups[normalizeRecipeCategory(key.toString())] = value.toDouble();
        }
      });
    }
    final rawRecipeCats = json['recipeCategories'];
    final rawProductCats = json['productCategories'];
    final rawBaseMarkup = json['baseMarkupPercent'];
    final rawAutoRecalc = json['autoRecalcPrices'];
    final rawSyncEnabled = json['syncEnabled'];
    final rawLastSyncAt = json['lastSyncAt'];
    final rawUpdatedAt = json['updatedAt'];
    return AppSettings(
      baseMarkupPercent:
          rawBaseMarkup is num ? rawBaseMarkup.toDouble() : 250,
      categoryMarkups: markups,
      recipeCategories: rawRecipeCats is List
          ? _sanitizeCategories(rawRecipeCats, kDefaultRecipeCategories)
          : null,
      productCategories: rawProductCats is List
          ? _sanitizeCategories(rawProductCats, kDefaultProductCategories)
          : null,
      autoRecalcPrices: rawAutoRecalc is bool ? rawAutoRecalc : true,
      syncEnabled: rawSyncEnabled is bool ? rawSyncEnabled : false,
      lastSyncAt: rawLastSyncAt is String
          ? DateTime.tryParse(rawLastSyncAt)
          : null,
      updatedAt: rawUpdatedAt is String ? DateTime.tryParse(rawUpdatedAt) : null,
    );
  }
}