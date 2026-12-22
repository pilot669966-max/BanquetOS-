import '../models/product.dart';
import '../models/recipe.dart';

/// Число из JSON ИИ: допускает num и строку («2,5») как запасной вариант.
double _num(dynamic value) {
  if (value is num) return value.isFinite ? value.toDouble() : 0;
  if (value is String) {
    final parsed = double.tryParse(value.trim().replaceAll(',', '.'));
    return parsed != null && parsed.isFinite ? parsed : 0;
  }
  return 0;
}

/// Безопасное чтение строкового/списочного/объектного значения из JSON.
String _string(dynamic value) => value is String ? value : '';

List<dynamic> _list(dynamic value) => value is List ? value : const [];

Map<String, dynamic>? _asMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return {
      for (final entry in value.entries) entry.key.toString(): entry.value,
    };
  }
  return null;
}

/// Регулярное выражение фасовки/объёма в названии товара:
/// «1000г», «1 кг», «2.5 кг», «500 г», «0,5 л», «250 мл» и т.п.
final RegExp _packageWeightRe = RegExp(
  r'(\d+(?:[.,]\d+)?)\s*(кг|kg|грамм(?:ов|а)?|гр|г|g|миллилитр(?:ов|а)?|мл|ml|литр(?:ов|а)?|л|l)(?![а-яёa-z])',
  caseSensitive: false,
);

/// Вес/объём одной упаковки в килограммах, извлечённый из названия товара.
/// Возвращает null, если фасовка в названии не указана.
/// Для жидкостей 1 л принимается за 1 кг.
double? parsePackageWeightKg(String name) {
  for (final match in _packageWeightRe.allMatches(name)) {
    final value = double.tryParse(match.group(1)!.replaceAll(',', '.'));
    if (value == null || value <= 0) continue;
    final unit = match.group(2)!.toLowerCase();
    if (unit == 'кг' ||
        unit == 'kg' ||
        unit == 'л' ||
        unit == 'l' ||
        unit.startsWith('литр')) {
      return value;
    }
    // Граммы и миллилитры переводим в килограммы/литры.
    return value / 1000;
  }
  return null;
}

/// Позиция чека/накладной/прайса, распознанная ИИ (Этап 5).
class ScannedItem {
  ScannedItem({
    required this.name,
    this.category = Product.defaultCategory,
    this.unit = ProductUnit.kilogram,
    this.quantity = 1,
    this.pricePerUnit = 0,
    this.totalWeightGrams,
  });

  final String name;

  /// Категория товара от ИИ (если не указана — «Прочее»).
  final String category;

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
    final unit = _unitFromLabel(_string(json['unit']));
    final weight = _num(json['totalWeightGrams']);
    final quantity = _num(json['quantity']);
    final rawCategory = _string(json['category']).trim();
    return ScannedItem(
      name: _string(json['name']).trim(),
      category: rawCategory.isEmpty ? Product.defaultCategory : rawCategory,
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
        name: _string(json['name']).trim(),
        nettoGrams: _num(json['nettoGrams']),
      );
}

/// Ингредиент на вход LLM-нормализатора (сырое название + количество).
class NormalizationInput {
  const NormalizationInput({required this.rawName, this.amount = 0, this.unit = 'г'});

  final String rawName;
  final double amount;
  final String unit;

  Map<String, dynamic> toJson() => {'raw_name': rawName, 'amount': amount, 'unit': unit};
}

/// Нормализованный ингредиент — ответ Cloudflare Worker (LLM-нормализатор).
class NormalizedIngredient {
  const NormalizedIngredient({
    required this.rawName,
    this.canonicalName,
    this.amount = 0,
    this.unit = 'г',
    this.isHomonym = false,
    this.needsClarification = false,
    this.candidates = const [],
  });

  final String rawName;

  /// Каноническое название (null — тип не определён, см. needsClarification).
  final String? canonicalName;

  final double amount;
  final String unit;

  /// Омоним (масло/мука/сливки/молоко) — запрещено кэшировать глобально.
  final bool isHomonym;

  /// Требует уточнения пользователем.
  final bool needsClarification;

  /// Наиболее вероятные канонические варианты.
  final List<String> candidates;

  factory NormalizedIngredient.fromJson(Map<String, dynamic> json) {
    final rawUnit = json['unit'];
    final rawCanonical = json['canonical_name'];
    final candidates = <String>[];
    for (final item in _list(json['candidates'])) {
      if (item is! String) continue;
      final value = item.trim();
      if (value.isNotEmpty) candidates.add(value);
    }
    return NormalizedIngredient(
      rawName: _string(json['raw_name']).trim(),
      canonicalName: rawCanonical is String ? rawCanonical : null,
      amount: _num(json['amount']),
      unit: rawUnit is String ? rawUnit.trim() : 'г',
      isHomonym: json['is_homonym'] == true,
      needsClarification: json['needs_clarification'] == true,
      candidates: candidates,
    );
  }
}

/// Результат нормализации списка ингредиентов.
class NormalizationResult {
  const NormalizationResult({this.ingredients = const []});

  final List<NormalizedIngredient> ingredients;

  factory NormalizationResult.fromJson(Map<String, dynamic> json) {
    final ingredients = <NormalizedIngredient>[];
    for (final item in _list(json['ingredients'])) {
      final map = _asMap(item);
      if (map == null) continue;
      ingredients.add(NormalizedIngredient.fromJson(map));
    }
    return NormalizationResult(ingredients: ingredients);
  }
}

/// Рецепт/ТТК, распознанный с фото или скриншота.
class ScannedRecipe {
  ScannedRecipe({
    required this.name,
    this.category = kDefaultRecipeCategory,
    this.yieldGrams = 0,
    List<ScannedIngredient>? ingredients,
    this.description = '',
  }) : ingredients = ingredients ?? [];

  final String name;
  final String category;
  final double yieldGrams;
  final List<ScannedIngredient> ingredients;
  final String description;

  factory ScannedRecipe.fromJson(Map<String, dynamic> json) {
    final categoryLabel = _string(json['category']).trim();
    final ingredients = <ScannedIngredient>[];
    for (final item in _list(json['ingredients'])) {
      final map = _asMap(item);
      if (map == null) continue;
      final ingredient = ScannedIngredient.fromJson(map);
      if (ingredient.name.isNotEmpty) ingredients.add(ingredient);
    }
    return ScannedRecipe(
      name: _string(json['name']).trim(),
      category: normalizeRecipeCategory(categoryLabel),
      yieldGrams: _num(json['yieldGrams']),
      ingredients: ingredients,
      description: _string(json['description']).trim(),
    );
  }
}