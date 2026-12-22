import '../data/waste_norms.dart';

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

/// Единица измерения продукта в базе сырья.
enum ProductUnit {
  gram('г'),
  kilogram('кг'),
  milliliter('мл'),
  liter('л'),
  piece('шт');

  const ProductUnit(this.label);
  final String label;

  static ProductUnit fromName(String? name) =>
      ProductUnit.values.firstWhere((e) => e.name == name, orElse: () => ProductUnit.kilogram);
}

/// База цены продукта: за 1 кг, за 100 г или за 1 штуку/единицу.
/// Для формул все цены приводятся к единой базе (цена за 1 кг нетто).
enum PriceBase {
  perKg('за 1 кг'),
  per100g('за 100 г'),
  perUnit('за 1 шт/ед.');

  const PriceBase(this.label);
  final String label;

  static PriceBase fromName(String? name) =>
      PriceBase.values.firstWhere((e) => e.name == name, orElse: () => PriceBase.perKg);
}

/// Продукт (сырье) из экрана «Продукты».
class Product {
  /// Категория по умолчанию для старых и автосозданных продуктов.
  static const String defaultCategory = 'Прочее';

  Product({
    required this.id,
    required this.name,
    this.category = defaultCategory,
    this.isExcludedFromPurchase = false,
    this.unit = ProductUnit.kilogram,
    this.grossWeight = 1000,
    this.nettoWeight = 1000,
    this.price = 0,
    this.priceBase = PriceBase.perKg,
    this.kcal = 0,
    this.protein = 0,
    this.fat = 0,
    this.carbs = 0,
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  final String id;

  /// Наименование, например «Куриное филе (охлажд.)».
  String name;

  /// Категория продукта (из редактируемого списка настроек).
  String category;

  /// Не включать продукт в список закупки (вода, базовые специи и т. п.).
  bool isExcludedFromPurchase;

  /// Единица учета при закупке (кг/л/шт...).
  ProductUnit unit;

  /// Вес брутто (г) — задается пользователем вручную.
  double grossWeight;

  /// Вес нетто (г) — задается пользователем вручную.
  double nettoWeight;

  /// Цена в BYN в базе [priceBase]. 0 = «Не указана цена».
  double price;

  /// База цены (за 1 кг / за 100 г / за единицу).
  PriceBase priceBase;

  // КБЖУ на 100 г продукта.
  double kcal;
  double protein;
  double fat;
  double carbs;

  final DateTime createdAt;
  DateTime updatedAt;

  /// Признак «Не указана цена» (продукт создан сканером рецепта).
  bool get hasNoPrice => price <= 0;

  /// Максимально допустимый процент отхода: 100% и выше запрещены,
  /// иначе вес/цена нетто делятся на ноль.
  static const double maxWastePercent = 99.0;

  static double _finite(double value, [double fallback = 0]) =>
      value.isFinite ? value : fallback;

  /// Приведение процента отхода к безопасному диапазону [0, maxWastePercent].
  /// Нечисловые значения (NaN/Infinity) и отрицательные дают 0.
  static double _normalizeWastePercent(double? value) {
    if (value == null || !value.isFinite || value <= 0) return 0;
    return value.clamp(0, maxWastePercent).toDouble();
  }

  /// Ручной процент отхода по брутто/нетто (fallback, если норма не найдена).
  double get _manualWastePercent {
    if (!grossWeight.isFinite || grossWeight <= 0) return 0;
    final netto = _finite(nettoWeight);
    final waste = (grossWeight - netto) / grossWeight * 100;
    return _normalizeWastePercent(waste);
  }

  /// Процент отхода на заданную дату: сезонная норма (если продукт сопоставлен),
  /// иначе fallback на ручной расчёт из grossWeight / nettoWeight.
  double wastePercentFor(DateTime date) {
    final normPercent = WasteNorms().findWastePercent(name, date);
    if (normPercent != null) return _normalizeWastePercent(normPercent);
    return _manualWastePercent;
  }

  /// Коэффициент отхода (нетто -> брутто) на заданную дату.
  double wasteFactorFor(DateTime date) {
    final percent = wastePercentFor(date);
    final factor = 100 / (100 - percent);
    return factor.isFinite && factor > 0 ? factor : 1.0;
  }

  /// Цена 1 кг нетто на заданную дату с учётом сезонной нормы.
  /// Цена нетто = цена брутто / (1 - отход / 100).
  double pricePerKgNettoFor(DateTime date) {
    final nettoShare = 1 - wastePercentFor(date) / 100;
    if (!nettoShare.isFinite || nettoShare <= 0) return 0;
    return _finite(pricePerKgGross / nettoShare);
  }

  /// Брутто (г) из нетто (г) на заданную дату.
  double grossFromNettoFor(double nettoGrams, DateTime date) {
    final safeNetto = _finite(nettoGrams);
    return _finite(safeNetto * wasteFactorFor(date));
  }

  /// Нетто (г) из брутто (г) на заданную дату.
  /// Нетто = брутто × (1 - отход / 100).
  double nettoFromGrossFor(double grossGrams, DateTime date) {
    final safeGross = _finite(grossGrams);
    if (safeGross <= 0) return 0;
    final percent = wastePercentFor(date);
    if (percent <= 0) return safeGross;
    final netto = safeGross * (1 - percent / 100);
    return netto.isFinite && netto > 0 ? netto : 0;
  }

  /// Старый геттер — обёртка date-aware API на текущую дату (обратная совместимость).
  double get wastePercent => wastePercentFor(DateTime.now());

  /// Старый геттер — обёртка date-aware API на текущую дату (обратная совместимость).
  double get wasteFactor => wasteFactorFor(DateTime.now());

  /// Цена 1 кг брутто в BYN (приведение к единой базе).
  /// Цена за кг брутто = цена закупки / брутто (г) × 1000.
  double get pricePerKgGross {
    final safePrice = _finite(price);
    if (safePrice <= 0) return 0;
    switch (priceBase) {
      case PriceBase.perKg:
        return safePrice;
      case PriceBase.per100g:
        return _finite(safePrice * 10);
      case PriceBase.perUnit:
        // Для штучных продуктов цена за кг считается через средний вес штуки.
        if (!grossWeight.isFinite || grossWeight <= 0) return 0;
        return _finite(safePrice / grossWeight * 1000);
    }
  }

  /// Старый геттер — обёртка pricePerKgNettoFor(DateTime.now()).
  double get pricePerKgNetto => pricePerKgNettoFor(DateTime.now());

  /// Старый метод — обёртка grossFromNettoFor(netto, DateTime.now()).
  double grossFromNetto(double nettoGrams) =>
      grossFromNettoFor(nettoGrams, DateTime.now());

  /// Старый метод — обёртка nettoFromGrossFor(gross, DateTime.now()).
  double nettoFromGross(double grossGrams) =>
      nettoFromGrossFor(grossGrams, DateTime.now());

  /// Синонимы date-aware API (совместимость с предыдущей версией кода).
  double effectiveWastePercent(DateTime date) => wastePercentFor(date);
  double effectiveWasteFactor(DateTime date) => wasteFactorFor(date);
  double get effectiveWastePercentNow => wastePercentFor(DateTime.now());
  double get effectiveWasteFactorNow => wasteFactorFor(DateTime.now());

  Product copyWith({
    String? name,
    String? category,
    bool? isExcludedFromPurchase,
    ProductUnit? unit,
    double? grossWeight,
    double? nettoWeight,
    double? price,
    PriceBase? priceBase,
    double? kcal,
    double? protein,
    double? fat,
    double? carbs,
  }) {
    return Product(
      id: id,
      name: name ?? this.name,
      category: category ?? this.category,
      isExcludedFromPurchase:
          isExcludedFromPurchase ?? this.isExcludedFromPurchase,
      unit: unit ?? this.unit,
      grossWeight: grossWeight ?? this.grossWeight,
      nettoWeight: nettoWeight ?? this.nettoWeight,
      price: price ?? this.price,
      priceBase: priceBase ?? this.priceBase,
      kcal: kcal ?? this.kcal,
      protein: protein ?? this.protein,
      fat: fat ?? this.fat,
      carbs: carbs ?? this.carbs,
      createdAt: createdAt,
      updatedAt: DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'category': category,
        'isExcludedFromPurchase': isExcludedFromPurchase,
        'unit': unit.name,
        'grossWeight': grossWeight,
        'nettoWeight': nettoWeight,
        'price': price,
        'priceBase': priceBase.name,
        'kcal': kcal,
        'protein': protein,
        'fat': fat,
        'carbs': carbs,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory Product.fromJson(Map<String, dynamic> json) {
    final rawCategory = _stringOr(json, 'category').trim();
    final rawUnit = json['unit'];
    final rawPriceBase = json['priceBase'];
    return Product(
      id: _requiredId(json, 'id'),
      name: _stringOr(json, 'name'),
      category: rawCategory.isEmpty ? defaultCategory : rawCategory,
      isExcludedFromPurchase: json['isExcludedFromPurchase'] == true,
      unit: ProductUnit.fromName(rawUnit is String ? rawUnit : null),
      grossWeight: _doubleOr(json, 'grossWeight', 1000),
      nettoWeight: _doubleOr(json, 'nettoWeight', 1000),
      price: _doubleOr(json, 'price', 0),
      priceBase: PriceBase.fromName(rawPriceBase is String ? rawPriceBase : null),
      kcal: _doubleOr(json, 'kcal', 0),
      protein: _doubleOr(json, 'protein', 0),
      fat: _doubleOr(json, 'fat', 0),
      carbs: _doubleOr(json, 'carbs', 0),
      createdAt: _dateOr(json, 'createdAt'),
      updatedAt: _dateOr(json, 'updatedAt'),
    );
  }
}