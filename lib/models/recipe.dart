/// Категория блюда по умолчанию (для старых записей без категории).
const String kDefaultRecipeCategory = 'Горячее';

/// Стандартный список категорий блюд (редактируется в настройках).
const List<String> kDefaultRecipeCategories = [
  'Холодные закуски',
  'Салаты',
  'Горячее',
  'Гарниры',
  'Десерты',
  'Напитки',
];

/// Старые имена enum-категорий из ранее сохранённых JSON.
const Map<String, String> _legacyRecipeCategoryNames = {
  'coldAppetizers': 'Холодные закуски',
  'salads': 'Салаты',
  'hot': 'Горячее',
  'sides': 'Гарниры',
  'desserts': 'Десерты',
  'drinks': 'Напитки',
};

/// Приводит сохранённое значение категории к русской подписи.
/// Поддерживает старые enum-имена и произвольные пользовательские категории.
String normalizeRecipeCategory(String? raw) {
  final text = (raw ?? '').trim();
  if (text.isEmpty) return kDefaultRecipeCategory;
  return _legacyRecipeCategoryNames[text] ?? text;
}

/// Ингредиент в ТТК: продукт из базы + вес нетто (г).
/// Брутто считается автоматически по коэффициенту отхода продукта.
class RecipeIngredient {
  RecipeIngredient({
    required this.productId,
    required this.productName,
    this.nettoGrams = 0,
    this.rawName,
    this.needsClarification = false,
    this.candidates = const [],
  });

  final String productId;

  /// Наименование продукта (денормализовано для отображения и экспорта).
  String productName;

  /// Вес нетто (г) на 1 порцию блюда.
  double nettoGrams;

  /// Исходное название до нормализации (для повторного сопоставления).
  final String? rawName;

  /// Требует уточнения (омоним или продукт не найден в справочнике).
  final bool needsClarification;

  /// Канонические варианты для быстрого уточнения.
  final List<String> candidates;

  Map<String, dynamic> toJson() => {
        'productId': productId,
        'productName': productName,
        'nettoGrams': nettoGrams,
        if (rawName != null) 'rawName': rawName,
        'needsClarification': needsClarification,
        'candidates': candidates,
      };

  factory RecipeIngredient.fromJson(Map<String, dynamic> json) => RecipeIngredient(
        productId: json['productId'] as String,
        productName: (json['productName'] as String?) ?? '',
        nettoGrams: (json['nettoGrams'] as num?)?.toDouble() ?? 0,
        rawName: json['rawName'] as String?,
        needsClarification: json['needsClarification'] == true,
        candidates: (json['candidates'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
      );
}

/// Рецепт / технологическая карта блюда (ТТК).
class Recipe {
  Recipe({
    required this.id,
    required this.name,
    this.category = kDefaultRecipeCategory,
    List<RecipeIngredient>? ingredients,
    this.yieldGrams = 0,
    this.salePrice = 0,
    this.markupPercentOverride,
    this.description = '',
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : ingredients = ingredients ?? [],
        createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  final String id;

  /// Название блюда.
  String name;

  /// Название категории блюда (из редактируемого списка настроек).
  String category;

  /// Таблица ингредиентов (нетто, г на 1 порцию).
  List<RecipeIngredient> ingredients;

  /// Выход 1 порции готового блюда (г).
  double yieldGrams;

  /// Продажная цена 1 порции (BYN): себестоимость + наценка.
  double salePrice;

  /// Индивидуальная наценка (%) для этого блюда; null — брать из настроек.
  double? markupPercentOverride;

  /// Описание приготовления (многострочное).
  String description;

  final DateTime createdAt;
  DateTime updatedAt;

  /// Суммарный вес нетто всех ингредиентов (г на 1 порцию).
  double get totalNettoGrams {
    final value = ingredients.fold<double>(0, (sum, ing) {
      final grams = ing.nettoGrams;
      return sum + (grams.isFinite && grams > 0 ? grams : 0);
    });
    return value.isFinite ? value : 0;
  }

  Recipe copyWith({
    String? name,
    String? category,
    List<RecipeIngredient>? ingredients,
    double? yieldGrams,
    double? salePrice,
    double? markupPercentOverride,
    bool clearMarkupOverride = false,
    String? description,
  }) {
    return Recipe(
      id: id,
      name: name ?? this.name,
      category: category ?? this.category,
      ingredients: ingredients ?? this.ingredients,
      yieldGrams: yieldGrams ?? this.yieldGrams,
      salePrice: salePrice ?? this.salePrice,
      markupPercentOverride:
          clearMarkupOverride ? null : (markupPercentOverride ?? this.markupPercentOverride),
      description: description ?? this.description,
      createdAt: createdAt,
      updatedAt: DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'category': category,
        'ingredients': ingredients.map((e) => e.toJson()).toList(),
        'yieldGrams': yieldGrams,
        'salePrice': salePrice,
        'markupPercentOverride': markupPercentOverride,
        'description': description,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory Recipe.fromJson(Map<String, dynamic> json) => Recipe(
        id: json['id'] as String,
        name: (json['name'] as String?) ?? '',
        category: normalizeRecipeCategory(json['category'] as String?),
        ingredients: (json['ingredients'] as List<dynamic>? ?? [])
            .map((e) => RecipeIngredient.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        yieldGrams: (json['yieldGrams'] as num?)?.toDouble() ?? 0,
        salePrice: (json['salePrice'] as num?)?.toDouble() ?? 0,
        markupPercentOverride: (json['markupPercentOverride'] as num?)?.toDouble(),
        description: (json['description'] as String?) ?? '',
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? ''),
        updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? ''),
      );
}