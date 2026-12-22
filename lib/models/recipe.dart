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

/// Код цеха/этапа приготовления по умолчанию (для старых записей).
const String kDefaultKitchenStation = 'hot';

/// Коды цехов/этапов приготовления блюда.
const String kStationPrep24h = 'prep_24h';
const String kStationCold = 'cold';
const String kStationHot = 'hot';
const String kStationPlating = 'plating';

/// Порядок цехов/этапов для prep-листа и выбора в карточке рецепта.
const List<String> kKitchenStations = [
  kStationPrep24h,
  kStationCold,
  kStationHot,
  kStationPlating,
];

/// Подписи цехов/этапов.
const Map<String, String> kKitchenStationLabels = {
  kStationPrep24h: 'Заготовки за 24 ч',
  kStationCold: 'Холодный цех',
  kStationHot: 'Горячий цех',
  kStationPlating: 'Сборка на выезде',
};

/// Приводит сохранённое значение цеха к допустимому коду.
String normalizeKitchenStation(String? raw, {bool isSemiFinished = false}) {
  final text = (raw ?? '').trim();
  if (kKitchenStations.contains(text)) return text;
  return isSemiFinished ? kStationPrep24h : kDefaultKitchenStation;
}

/// Старые имена enum-категорий из ранее сохранённых JSON.
const Map<String, String> _legacyRecipeCategoryNames = {
  'coldAppetizers': 'Холодные закуски',
  'salads': 'Салаты',
  'hot': 'Горячее',
  'sides': 'Гарниры',
  'desserts': 'Десерты',
  'drinks': 'Напитки',
};

String _requiredId(Map<String, dynamic> json, String field) {
  final value = json[field];
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('Некорректное поле "$field"');
  }
  return value;
}

String _stringOr(Map<String, dynamic> json, String field, [String fallback = '']) {
  final value = json[field];
  return value is String ? value : fallback;
}

double _doubleOr(Map<String, dynamic> json, String field, double fallback) {
  final value = json[field];
  return value is num && value.isFinite ? value.toDouble() : fallback;
}

DateTime? _dateOr(Map<String, dynamic> json, String field) {
  final value = json[field];
  return value is String ? DateTime.tryParse(value) : null;
}

Map<String, dynamic>? _stringMap(Object? value) {
  if (value is! Map) return null;
  final result = <String, dynamic>{};
  for (final entry in value.entries) {
    if (entry.key is! String) return null;
    result[entry.key as String] = entry.value;
  }
  return result;
}

/// Приводит сохранённое значение категории к русской подписи.
/// Поддерживает старые enum-имена и произвольные пользовательские категории.
String normalizeRecipeCategory(String? raw) {
  final text = (raw ?? '').trim();
  if (text.isEmpty) return kDefaultRecipeCategory;
  return _legacyRecipeCategoryNames[text] ?? text;
}

/// Ингредиент в ТТК: продукт из базы либо полуфабрикат (вложенный рецепт)
/// + вес нетто (г).
/// Брутто продукта считается автоматически по коэффициенту отхода.
class RecipeIngredient {
  RecipeIngredient({
    this.productId,
    this.subRecipeId,
    required this.productName,
    this.nettoGrams = 0,
    this.rawName,
    this.needsClarification = false,
    this.candidates = const [],
  }) : assert(productId != null || subRecipeId != null,
            'Нужен productId или subRecipeId');

  /// Ссылка на продукт справочника; null для полуфабриката.
  final String? productId;

  /// Ссылка на рецепт-полуфабрикат; null для обычного продукта.
  final String? subRecipeId;

  /// Наименование продукта или полуфабриката (денормализовано).
  String productName;

  /// Вес нетто (г) на 1 порцию блюда (для П/Ф — требуемая закладка).
  double nettoGrams;

  bool get isSubRecipe => subRecipeId != null && subRecipeId!.isNotEmpty;

  /// Исходное название до нормализации (для повторного сопоставления).
  final String? rawName;

  /// Требует уточнения (омоним или продукт не найден в справочнике).
  final bool needsClarification;

  /// Канонические варианты для быстрого уточнения.
  final List<String> candidates;

  Map<String, dynamic> toJson() => {
        if (productId != null) 'productId': productId,
        if (subRecipeId != null) 'subRecipeId': subRecipeId,
        'productName': productName,
        'nettoGrams': nettoGrams,
        if (rawName != null) 'rawName': rawName,
        'needsClarification': needsClarification,
        'candidates': candidates,
      };

  factory RecipeIngredient.fromJson(Map<String, dynamic> json) {
    final rawProductId = json['productId'];
    final rawSubRecipeId = json['subRecipeId'];
    final productId = rawProductId is String && rawProductId.trim().isNotEmpty
        ? rawProductId
        : null;
    final subRecipeId = rawSubRecipeId is String && rawSubRecipeId.trim().isNotEmpty
        ? rawSubRecipeId
        : null;
    if (productId == null && subRecipeId == null) {
      throw const FormatException('Некорректная ссылка ингредиента');
    }
    final rawName = json['rawName'];
    final rawCandidates = json['candidates'];
    return RecipeIngredient(
      productId: productId,
      subRecipeId: subRecipeId,
      productName: _stringOr(json, 'productName'),
      nettoGrams: _doubleOr(json, 'nettoGrams', 0),
      rawName: rawName is String ? rawName : null,
      needsClarification: json['needsClarification'] == true,
      candidates: rawCandidates is List
          ? rawCandidates.map((e) => e.toString()).toList()
          : const <String>[],
    );
  }
}

/// Максимально допустимые потери при тепловой обработке (ужарка / уварка), %.
const double kMaxCookingLossPercent = 80.0;

/// Рецепт / технологическая карта блюда (ТТК).
class Recipe {
  Recipe({
    required this.id,
    required this.name,
    this.category = kDefaultRecipeCategory,
    List<RecipeIngredient>? ingredients,
    this.yieldGrams = 0,
    this.cookingLossPercent = 0.0,
    this.isSemiFinished = false,
    this.kitchenStation = kDefaultKitchenStation,
    this.salePrice = 0,
    this.markupPercentOverride,
    this.needsPriceReview = false,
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

  /// Выход 1 порции готового блюда (г). 0 — рассчитать автоматически
  /// по сырому нетто и проценту тепловой обработки.
  double yieldGrams;

  /// Потери массы при тепловой обработке (ужарка / уварка), 0–80 %.
  double cookingLossPercent;

  /// Полуфабрикат (соус, бульон, заготовка) — можно вкладывать в другие блюда.
  bool isSemiFinished;

  /// Цех/этап приготовления: prep_24h | cold | hot | plating.
  String kitchenStation;

  /// Продажная цена 1 порции (BYN): себестоимость + наценка.
  double salePrice;

  /// Индивидуальная наценка (%) для этого блюда; null — брать из настроек.
  double? markupPercentOverride;

  /// Требует пересмотра продажной цены после роста закупочных цен.
  bool needsPriceReview;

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

  /// Сырой вес нетто всех ингредиентов (г на 1 порцию).
  double get rawNetWeight => totalNettoGrams;

  /// Процент ужарки/уварки с защитой от некорректных значений.
  double get safeCookingLossPercent {
    final value = cookingLossPercent;
    if (!value.isFinite) return 0;
    return value.clamp(0.0, kMaxCookingLossPercent).toDouble();
  }

  /// Итоговый выход готового блюда после тепловой обработки (г).
  double get finalOutputWeight {
    final value =
        rawNetWeight * (1 - safeCookingLossPercent / 100);
    return value.isFinite && value > 0 ? value : 0;
  }

  /// Выход порции для расчётов: ручной override или расчётный после ужарки.
  double get outputWeightGrams {
    final manual = yieldGrams;
    if (manual.isFinite && manual > 0) return manual;
    return finalOutputWeight;
  }

  Recipe copyWith({
    String? name,
    String? category,
    List<RecipeIngredient>? ingredients,
    double? yieldGrams,
    double? cookingLossPercent,
    bool? isSemiFinished,
    String? kitchenStation,
    double? salePrice,
    double? markupPercentOverride,
    bool clearMarkupOverride = false,
    bool? needsPriceReview,
    String? description,
  }) {
    return Recipe(
      id: id,
      name: name ?? this.name,
      category: category ?? this.category,
      ingredients: ingredients ?? this.ingredients,
      yieldGrams: yieldGrams ?? this.yieldGrams,
      cookingLossPercent: cookingLossPercent ?? this.cookingLossPercent,
      isSemiFinished: isSemiFinished ?? this.isSemiFinished,
      kitchenStation: kitchenStation ?? this.kitchenStation,
      salePrice: salePrice ?? this.salePrice,
      markupPercentOverride:
          clearMarkupOverride ? null : (markupPercentOverride ?? this.markupPercentOverride),
      needsPriceReview: needsPriceReview ?? this.needsPriceReview,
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
        'cookingLossPercent': cookingLossPercent,
        'isSemiFinished': isSemiFinished,
        'kitchenStation': kitchenStation,
        'salePrice': salePrice,
        'markupPercentOverride': markupPercentOverride,
        'needsPriceReview': needsPriceReview,
        'description': description,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory Recipe.fromJson(Map<String, dynamic> json) {
    final ingredients = <RecipeIngredient>[];
    final rawIngredients = json['ingredients'];
    if (rawIngredients is List) {
      for (final raw in rawIngredients) {
        final map = _stringMap(raw);
        if (map == null) continue;
        try {
          ingredients.add(RecipeIngredient.fromJson(map));
        } catch (_) {
          // Повреждённый ингредиент пропускаем, остальные сохраняем.
        }
      }
    }
    final rawCategory = json['category'];
    final rawStation = json['kitchenStation'];
    final rawMarkup = json['markupPercentOverride'];
    final isSemiFinished = json['isSemiFinished'] == true;
    final rawCookingLoss = _doubleOr(json, 'cookingLossPercent', 0.0);
    return Recipe(
      id: _requiredId(json, 'id'),
      name: _stringOr(json, 'name'),
      category: normalizeRecipeCategory(
        rawCategory is String ? rawCategory : null,
      ),
      ingredients: ingredients,
      yieldGrams: _doubleOr(json, 'yieldGrams', 0),
      cookingLossPercent: rawCookingLoss.isFinite
          ? rawCookingLoss.clamp(0.0, kMaxCookingLossPercent).toDouble()
          : 0.0,
      isSemiFinished: isSemiFinished,
      kitchenStation: normalizeKitchenStation(
        rawStation is String ? rawStation : null,
        isSemiFinished: isSemiFinished,
      ),
      salePrice: _doubleOr(json, 'salePrice', 0),
      markupPercentOverride: rawMarkup is num && rawMarkup.isFinite
          ? rawMarkup.toDouble()
          : null,
      needsPriceReview: json['needsPriceReview'] == true,
      description: _stringOr(json, 'description'),
      createdAt: _dateOr(json, 'createdAt'),
      updatedAt: _dateOr(json, 'updatedAt'),
    );
  }
}