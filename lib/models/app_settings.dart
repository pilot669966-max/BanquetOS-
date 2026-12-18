import 'recipe.dart';

/// Настройки приложения: калькулятор маржи, синхронизация (SPEC.md, экран 4).
class AppSettings {
  AppSettings({
    this.baseMarkupPercent = 250,
    Map<RecipeCategory, double>? categoryMarkups,
    this.autoRecalcPrices = true,
    this.syncEnabled = false,
    this.lastSyncAt,
  }) : categoryMarkups = categoryMarkups ?? {};

  /// Базовый процент наценки (%), например 250%.
  double baseMarkupPercent;

  /// Индивидуальные проценты наценки по категориям блюд.
  Map<RecipeCategory, double> categoryMarkups;

  /// Автоматически пересчитывать продажные цены во всех рецептах
  /// при изменении наценки.
  bool autoRecalcPrices;

  /// Облачная синхронизация включена.
  bool syncEnabled;

  /// Время последней успешной синхронизации.
  DateTime? lastSyncAt;

  /// Наценка (%) для категории: индивидуальная или базовая.
  double markupFor(RecipeCategory category) {
    final value = categoryMarkups[category] ?? baseMarkupPercent;
    return value.isFinite ? value : 0;
  }

  /// Продажная цена (BYN) из себестоимости и наценки (%).
  double salePriceFromCost(double cost, {RecipeCategory? category}) {
    final markup = category == null
        ? (baseMarkupPercent.isFinite ? baseMarkupPercent : 0.0)
        : markupFor(category);
    final safeCost = cost.isFinite ? cost : 0.0;
    final sale = safeCost * (1 + markup / 100);
    return sale.isFinite ? sale : 0;
  }

  /// Чистая маржа (BYN) = продажная цена - себестоимость.
  double marginFromCost(double cost, {RecipeCategory? category}) =>
      salePriceFromCost(cost, category: category) - cost;

  /// Food-cost (%) = себестоимость / продажная цена * 100.
  double foodCostPercent(double cost, {RecipeCategory? category}) {
    final sale = salePriceFromCost(cost, category: category);
    if (!sale.isFinite || sale <= 0) return 0;
    final safeCost = cost.isFinite ? cost : 0.0;
    final value = safeCost / sale * 100;
    return value.isFinite ? value : 0;
  }

  AppSettings copyWith({
    double? baseMarkupPercent,
    Map<RecipeCategory, double>? categoryMarkups,
    bool? autoRecalcPrices,
    bool? syncEnabled,
    DateTime? lastSyncAt,
  }) {
    return AppSettings(
      baseMarkupPercent: baseMarkupPercent ?? this.baseMarkupPercent,
      categoryMarkups: categoryMarkups ?? this.categoryMarkups,
      autoRecalcPrices: autoRecalcPrices ?? this.autoRecalcPrices,
      syncEnabled: syncEnabled ?? this.syncEnabled,
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'baseMarkupPercent': baseMarkupPercent,
        'categoryMarkups':
            categoryMarkups.map((key, value) => MapEntry(key.name, value)),
        'autoRecalcPrices': autoRecalcPrices,
        'syncEnabled': syncEnabled,
        'lastSyncAt': lastSyncAt?.toIso8601String(),
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
        baseMarkupPercent: (json['baseMarkupPercent'] as num?)?.toDouble() ?? 250,
        categoryMarkups: (json['categoryMarkups'] as Map<String, dynamic>? ?? {})
            .map((key, value) => MapEntry(
                  RecipeCategory.fromName(key),
                  (value as num).toDouble(),
                )),
        autoRecalcPrices: (json['autoRecalcPrices'] as bool?) ?? true,
        syncEnabled: (json['syncEnabled'] as bool?) ?? false,
        lastSyncAt: DateTime.tryParse(json['lastSyncAt'] as String? ?? ''),
      );
}