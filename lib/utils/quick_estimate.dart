import '../models/app_settings.dart';
import '../models/menu_template.dart';
import '../models/product.dart';
import '../models/recipe.dart';
import 'recipe_resolver.dart';

/// Безопасное неотрицательное число: <= 0 и нефинитные значения дают 0.
double _nonNegative(double value) {
  if (!value.isFinite || value <= 0) return 0;
  return value;
}

/// Строка быстрого расчёта сметы: блюдо из шаблона меню с порциями и ценами.
class QuickEstimateLine {
  QuickEstimateLine({
    required this.recipeId,
    required this.dishName,
    this.category = kDefaultRecipeCategory,
    this.yieldGrams = 0,
    this.portions = 0,
    this.costPerPortion = 0,
    this.pricePerPortion = 0,
  });

  /// Ссылка на рецепт в «Кулинарной книге».
  final String recipeId;

  String dishName;
  String category;

  /// Выход 1 порции (г).
  double yieldGrams;

  /// Количество порций.
  double portions;

  /// Себестоимость 1 порции (BYN).
  double costPerPortion;

  /// Цена 1 порции для клиента (BYN).
  double pricePerPortion;

  /// Себестоимость позиции (BYN) = себестоимость порции * порции.
  double get foodCost => _nonNegative(costPerPortion * portions);

  /// Сумма позиции для клиента (BYN) = цена порции * порции.
  double get lineTotal => _nonNegative(pricePerPortion * portions);

  /// Общий вес позиции (кг) = выход 1 порции * порции / 1000.
  double get totalWeightKg => _nonNegative(yieldGrams * portions / 1000);

  QuickEstimateLine copyWith({
    String? dishName,
    String? category,
    double? yieldGrams,
    double? portions,
    double? costPerPortion,
    double? pricePerPortion,
  }) {
    return QuickEstimateLine(
      recipeId: recipeId,
      dishName: dishName ?? this.dishName,
      category: category ?? this.category,
      yieldGrams: yieldGrams ?? this.yieldGrams,
      portions: portions ?? this.portions,
      costPerPortion: costPerPortion ?? this.costPerPortion,
      pricePerPortion: pricePerPortion ?? this.pricePerPortion,
    );
  }
}

/// Итоги сметы по списку позиций.
class QuickEstimateSummary {
  QuickEstimateSummary({required this.lines});

  List<QuickEstimateLine> lines;

  /// Общая себестоимость блюд (BYN).
  double get totalCost {
    final value = lines.fold<double>(0, (sum, line) => sum + line.foodCost);
    return _nonNegative(value);
  }

  /// Общая сумма для клиента (BYN).
  double get totalRevenue {
    final value = lines.fold<double>(0, (sum, line) => sum + line.lineTotal);
    return _nonNegative(value);
  }

  /// Маржа (BYN) = выручка - себестоимость.
  double get margin => _nonNegative(totalRevenue - totalCost);

  /// Фудкост (%) = себестоимость / выручка * 100; при нулевой выручке — 0.
  double get foodCostPercent {
    final revenue = totalRevenue;
    if (revenue <= 0) return 0;
    return _nonNegative(totalCost / revenue * 100);
  }

  /// Общий вес блюд (кг).
  double get totalWeightKg {
    final value = lines.fold<double>(0, (sum, line) => sum + line.totalWeightKg);
    return _nonNegative(value);
  }
}

/// Строит позицию сметы из рецепта: себестоимость по текущим ценам,
/// выход из ТТК, цена из salePrice или по наценке настроек.
QuickEstimateLine quickEstimateLineFromRecipe({
  required Recipe recipe,
  required double portions,
  required Map<String, Recipe> recipes,
  required Map<String, Product> products,
  required AppSettings settings,
  DateTime? date,
}) {
  final calcDate = date ?? DateTime.now();
  final cost = recipeCostPerPortion(recipe, recipes, products, calcDate);
  final yieldGrams = _nonNegative(recipe.outputWeightGrams);
  final salePrice = recipe.salePrice;
  final price = salePrice.isFinite && salePrice > 0
      ? salePrice
      : settings.salePriceFromCost(cost, category: recipe.category);
  return QuickEstimateLine(
    recipeId: recipe.id,
    dishName: recipe.name,
    category: recipe.category,
    yieldGrams: yieldGrams,
    portions: portions.isFinite ? portions : 0,
    costPerPortion: cost,
    pricePerPortion: price,
  );
}

/// Строит позиции сметы по шаблону меню с масштабированием порций на гостей.
/// Отсутствующие в справочнике рецепты пропускаются; дубликаты сохраняются.
List<QuickEstimateLine> quickEstimateLinesFromTemplate({
  required MenuTemplate template,
  required int guestCount,
  required Map<String, Recipe> recipes,
  required Map<String, Product> products,
  required AppSettings settings,
  DateTime? date,
}) {
  final calcDate = date ?? DateTime.now();
  final result = <QuickEstimateLine>[];
  final baseGuests = template.baseGuestsCount;
  for (final item in template.items) {
    final recipe = recipes[item.recipeId];
    if (recipe == null) continue;
    double portions;
    if (guestCount > 0 && baseGuests > 0 && item.basePortions.isFinite) {
      portions = item.basePortions * guestCount / baseGuests;
    } else {
      portions = item.basePortions;
    }
    result.add(
      quickEstimateLineFromRecipe(
        recipe: recipe,
        portions: portions.isFinite ? portions : 0,
        recipes: recipes,
        products: products,
        settings: settings,
        date: calcDate,
      ),
    );
  }
  return result;
}
