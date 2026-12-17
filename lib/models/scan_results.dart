import '../models/product.dart';
import '../models/recipe.dart';

/// Число из JSON ИИ: допускает num и строку («2,5») как запасной вариант.
double _num(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is String) {
    return double.tryParse(value.trim().replaceAll(',', '.')) ?? 0;
  }
  return 0;
}

/// Позиция чека/накладной/прайса, распознанная ИИ (Этап 5).
class ScannedItem {
  ScannedItem({
    required this.name,
    this.unit = ProductUnit.kilogram,
    this.quantity = 1,
    this.pricePerUnit = 0,
    this.totalWeightGrams,
  });

  final String name;

  /// Единица учета позиции (кг/г/л/мл/шт).
  final ProductUnit unit;

  /// Количество в единицах [unit].
  final double quantity;

  /// Цена BYN за 1 единицу [unit] (за 1 кг, 1 г, 1 шт...).
  final double pricePerUnit;

  /// Общий вес позиции в граммах, если удалось определить (для штучных).
  final double? totalWeightGrams;

  /// База цены продукта в БД, соответствующая единице позиции.
  PriceBase get priceBase {
    switch (unit) {
      case ProductUnit.gram:
      case ProductUnit.milliliter:
        return PriceBase.per100g;
      case ProductUnit.piece:
        return PriceBase.perUnit;
      case ProductUnit.kilogram:
      case ProductUnit.liter:
        return PriceBase.perKg;
    }
  }

  /// Цена в базе [priceBase] (за 1 кг / за 100 г / за 1 шт).
  double get priceInBase {
    switch (priceBase) {
      case PriceBase.per100g:
        return pricePerUnit * 100;
      case PriceBase.perKg:
      case PriceBase.perUnit:
        return pricePerUnit;
    }
  }

  /// Сумма позиции BYN (цена за единицу * количество).
  double get total => pricePerUnit * quantity;

  factory ScannedItem.fromJson(Map<String, dynamic> json) {
    final unit = _unitFromLabel(json['unit']?.toString());
    final weight = _num(json['totalWeightGrams']);
    final quantity = _num(json['quantity']);
    return ScannedItem(
      name: (json['name'] as String? ?? '').trim(),
      unit: unit,
      quantity: quantity > 0 ? quantity : 1,
      pricePerUnit: _num(json['pricePerUnit']),
      totalWeightGrams: weight > 0 ? weight : null,
    );
  }

  static ProductUnit _unitFromLabel(String? label) {
    final text = (label ?? '').trim().toLowerCase();
    if (text.startsWith('шт') || text.startsWith('ед')) return ProductUnit.piece;
    if (text == 'г' || text == 'гр' || text.startsWith('грамм')) return ProductUnit.gram;
    if (text == 'мл' || text.startsWith('милли')) return ProductUnit.milliliter;
    if (text == 'л' || text.startsWith('литр')) return ProductUnit.liter;
    return ProductUnit.kilogram;
  }
}

/// КБЖУ на 100 г, распознанные с этикетки или найденные ИИ.
class KbjuResult {
  const KbjuResult({
    required this.kcal,
    required this.protein,
    required this.fat,
    required this.carbs,
  });

  final double kcal;
  final double protein;
  final double fat;
  final double carbs;

  bool get isEmpty => kcal <= 0 && protein <= 0 && fat <= 0 && carbs <= 0;

  factory KbjuResult.fromJson(Map<String, dynamic> json) => KbjuResult(
        kcal: _num(json['kcal']),
        protein: _num(json['protein']),
        fat: _num(json['fat']),
        carbs: _num(json['carbs']),
      );
}

/// Ингредиент рецепта, распознанного с фото (нетто, г на 1 порцию).
class ScannedIngredient {
  ScannedIngredient({required this.name, this.nettoGrams = 0});

  final String name;
  final double nettoGrams;

  factory ScannedIngredient.fromJson(Map<String, dynamic> json) => ScannedIngredient(
        name: (json['name'] as String? ?? '').trim(),
        nettoGrams: _num(json['nettoGrams']),
      );
}

/// Рецепт/ТТК, распознанный с фото или скриншота.
class ScannedRecipe {
  ScannedRecipe({
    required this.name,
    this.category = RecipeCategory.hot,
    this.yieldGrams = 0,
    List<ScannedIngredient>? ingredients,
    this.description = '',
  }) : ingredients = ingredients ?? [];

  final String name;
  final RecipeCategory category;
  final double yieldGrams;
  final List<ScannedIngredient> ingredients;
  final String description;

  factory ScannedRecipe.fromJson(Map<String, dynamic> json) {
    final categoryLabel = (json['category'] as String? ?? '').trim();
    final category = RecipeCategory.values.firstWhere(
      (c) => c.label.toLowerCase() == categoryLabel.toLowerCase() || c.name == categoryLabel,
      orElse: () => RecipeCategory.hot,
    );
    return ScannedRecipe(
      name: (json['name'] as String? ?? '').trim(),
      category: category,
      yieldGrams: _num(json['yieldGrams']),
      ingredients: (json['ingredients'] as List<dynamic>? ?? [])
          .map((e) => ScannedIngredient.fromJson(Map<String, dynamic>.from(e as Map)))
          .where((e) => e.name.isNotEmpty)
          .toList(),
      description: (json['description'] as String? ?? '').trim(),
    );
  }
}