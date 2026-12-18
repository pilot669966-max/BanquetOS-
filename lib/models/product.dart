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

  static double _finite(double value, [double fallback = 0]) =>
      value.isFinite ? value : fallback;

  /// Процент отхода: (брутто - нетто) / брутто * 100.
  double get wastePercent {
    if (!grossWeight.isFinite || grossWeight <= 0) return 0;
    final netto = _finite(nettoWeight);
    final waste = (grossWeight - netto) / grossWeight * 100;
    if (!waste.isFinite) return 0;
    return waste.clamp(0, 100).toDouble();
  }

  /// Коэффициент отхода (нетто -> брутто): брутто / нетто.
  double get wasteFactor {
    if (!nettoWeight.isFinite || nettoWeight <= 0) return 1;
    if (!grossWeight.isFinite || grossWeight < 0) return 1;
    final factor = grossWeight / nettoWeight;
    return factor.isFinite && factor > 0 ? factor : 1;
  }

  /// Цена 1 кг брутто в BYN (приведение к единой базе).
  double get pricePerKgGross {
    final safePrice = _finite(price);
    switch (priceBase) {
      case PriceBase.perKg:
        return safePrice;
      case PriceBase.per100g:
        return safePrice * 10;
      case PriceBase.perUnit:
        // Для штучных продуктов цена за кг считается через средний вес штуки.
        if (!grossWeight.isFinite || grossWeight <= 0) return safePrice;
        final perKg = safePrice / (grossWeight / 1000);
        return perKg.isFinite ? perKg : 0;
    }
  }

  /// Стоимость 1 кг чистого веса нетто в BYN (с учетом отхода).
  double get pricePerKgNetto => _finite(pricePerKgGross * wasteFactor);

  /// Брутто (г) из нетто (г) по коэффициенту отхода продукта.
  double grossFromNetto(double nettoGrams) {
    final safeNetto = _finite(nettoGrams);
    return _finite(safeNetto * wasteFactor);
  }

  /// Нетто (г) из брутто (г) по проценту отхода продукта.
  double nettoFromGross(double grossGrams) {
    final safeGross = _finite(grossGrams);
    if (safeGross <= 0) return 0;
    final netto = safeGross * (1 - wastePercent / 100);
    return netto.isFinite && netto > 0 ? netto : 0;
  }

  Product copyWith({
    String? name,
    String? category,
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
    final rawCategory = (json['category'] as String?)?.trim() ?? '';
    return Product(
        id: json['id'] as String,
        name: (json['name'] as String?) ?? '',
        category: rawCategory.isEmpty ? defaultCategory : rawCategory,
        unit: ProductUnit.fromName(json['unit'] as String?),
        grossWeight: (json['grossWeight'] as num?)?.toDouble() ?? 1000,
        nettoWeight: (json['nettoWeight'] as num?)?.toDouble() ?? 1000,
        price: (json['price'] as num?)?.toDouble() ?? 0,
        priceBase: PriceBase.fromName(json['priceBase'] as String?),
        kcal: (json['kcal'] as num?)?.toDouble() ?? 0,
        protein: (json['protein'] as num?)?.toDouble() ?? 0,
        fat: (json['fat'] as num?)?.toDouble() ?? 0,
        carbs: (json['carbs'] as num?)?.toDouble() ?? 0,
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? ''),
        updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? ''),
      );
  }
}