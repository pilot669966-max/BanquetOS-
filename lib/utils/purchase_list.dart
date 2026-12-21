import '../data/database_service.dart';
import '../models/banquet_order.dart';
import '../models/product.dart';
import 'formatters.dart';
import 'purchase_categories.dart';
import 'recipe_resolver.dart';

/// Сводная позиция закупки: ингредиент, просуммированный по всем блюдам
/// заказа с учётом кол-ва порций и коэффициента отхода (нетто -> брутто).
class PurchaseItem {
  PurchaseItem({
    required this.productId,
    required this.name,
    this.category = Product.defaultCategory,
    required this.unit,
    required this.grossGrams,
    required this.pricePerKgGross,
    required this.pieceWeight,
  });

  final String productId;
  final String name;

  /// Категория продукта для группировки списка закупки.
  final String category;

  /// Единица учёта продукта (кг/л/шт).
  final ProductUnit unit;

  /// Закупочный вес брутто (г).
  final double grossGrams;

  /// Цена 1 кг брутто (BYN), приведённая к единой базе.
  final double pricePerKgGross;

  /// Вес брутто 1 штуки (г) — для штучных продуктов.
  final double pieceWeight;

  static double _finite(double value) => value.isFinite ? value : 0;

  bool get hasPrice => pricePerKgGross.isFinite && pricePerKgGross > 0;

  /// Ориентировочная стоимость закупки (BYN).
  double get cost => _finite(_finite(grossGrams) / 1000 * _finite(pricePerKgGross));

  /// Закупочное количество в единице учёта продукта.
  /// Для жидкостей плотность принимается ~1 г/мл.
  double get quantity {
    final gross = _finite(grossGrams);
    switch (unit) {
      case ProductUnit.gram:
      case ProductUnit.kilogram:
      case ProductUnit.milliliter:
      case ProductUnit.liter:
        return gross / 1000;
      case ProductUnit.piece:
        return pieceWeight.isFinite && pieceWeight > 0
            ? gross / pieceWeight
            : gross / 1000;
    }
  }

  String get unitLabel {
    switch (unit) {
      case ProductUnit.gram:
      case ProductUnit.kilogram:
        return 'кг';
      case ProductUnit.milliliter:
      case ProductUnit.liter:
        return 'л';
      case ProductUnit.piece:
        return pieceWeight > 0 ? 'шт' : 'кг';
    }
  }

  /// Количество с единицей для вывода: «4 г», «1,5 кг», «4 мл», «1,5 л»,
  /// «5 шт (расчёт: 4,6 шт)» или «4 шт».
  String get quantityLabel {
    final gross = _finite(grossGrams);
    switch (unit) {
      case ProductUnit.gram:
      case ProductUnit.kilogram:
        return _measureLabel(gross, 'г', 'кг');
      case ProductUnit.milliliter:
      case ProductUnit.liter:
        return _measureLabel(gross, 'мл', 'л');
      case ProductUnit.piece:
        if (pieceWeight.isFinite && pieceWeight > 0) {
          return _pieceLabel(gross / pieceWeight);
        }
        return _measureLabel(gross, 'г', 'кг');
    }
  }

  /// Название для вывода: первая буква заглавная, остальные строчные.
  String get displayName => capitalizeFirst(name);

  static const double _upsellEps = 1e-7;

  /// Округление половины вверх без ошибок двоичного представления
  /// (2,675 кг → 2,68 кг, а не 2,67).
  static double _roundHalfUp(double value, int decimals) {
    var factor = 1.0;
    for (var i = 0; i < decimals; i++) {
      factor *= 10;
    }
    return (value * factor + 0.5 + 1e-9).floorToDouble() / factor;
  }

  /// Масса/объём: < 1000 малых единиц — в г/мл, иначе в кг/л.
  static String _measureLabel(double smallValue, String smallUnit, String largeUnit) {
    if (smallValue <= 0) return '0 $smallUnit';
    if (smallValue >= 1000) {
      final large = _roundHalfUp(smallValue / 1000, 2);
      return '${AppFormats.number(large, decimals: 2)} $largeUnit';
    }
    final rounded = smallValue >= 10
        ? _roundHalfUp(smallValue, 0)
        : _roundHalfUp(smallValue, 1);
    // 999,6 г после округления — это уже 1 кг.
    if (rounded >= 1000) return '${AppFormats.number(rounded / 1000, decimals: 2)} $largeUnit';
    if (rounded >= 10) return '${rounded.round()} $smallUnit';
    return '${AppFormats.number(rounded, decimals: 1)} $smallUnit';
  }

  /// Штучное: к покупке округляем вверх, точный расчёт показываем в скобках.
  static String _pieceLabel(double quantity) {
    final q = quantity.isFinite && quantity > 0 ? quantity : 0.0;
    if (q == 0) return '0 шт';
    final purchase = (q - _upsellEps).ceil();
    final buy = purchase < 1 ? 1 : purchase;
    // Расчёт округляем вверх до 2 знаков, чтобы он не противоречил закупке.
    final exact = (q * 100 - _upsellEps).ceilToDouble() / 100;
    if ((exact - buy).abs() < _upsellEps) return '$buy шт';
    return '$buy шт (расчёт: ${AppFormats.number(exact, decimals: 2)} шт)';
  }
}

/// Позиции одной категории в списке закупки.
class PurchaseGroup {
  const PurchaseGroup({required this.title, required this.items});

  final String title;
  final List<PurchaseItem> items;
}

/// Список закупки по заказу.
class PurchaseList {
  PurchaseList({
    required this.items,
    required this.missingRecipeDishes,
    this.excludedItems = const [],
  });

  /// Позиции, включённые в закупку.
  final List<PurchaseItem> items;

  /// Базовые расходники, исключённые из закупки (вода, специи и т. п.).
  final List<PurchaseItem> excludedItems;

  /// Кол-во блюд заказа, чьи ТТК удалены из книги: ингредиенты не учтены.
  final int missingRecipeDishes;

  /// Непустые категории в порядке прохода по магазину.
  List<PurchaseGroup> get groups {
    final byCategory = <String, List<PurchaseItem>>{};
    for (final item in items) {
      final category =
          item.category.trim().isEmpty ? Product.defaultCategory : item.category;
      byCategory.putIfAbsent(category, () => []).add(item);
    }
    final categories = byCategory.keys.toList()
      ..sort(comparePurchaseCategories);
    return [
      for (final category in categories)
        PurchaseGroup(
          title: category,
          items: byCategory[category]!
            ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
        ),
    ];
  }

  /// Итоговая сумма закупки (BYN) по позициям с указанной ценой.
  double get totalCost => items.fold(0, (sum, item) => sum + item.cost);

  int get noPriceCount => items.where((item) => !item.hasPrice).length;

  /// Компактная сноска: «Вода — 197 г, Соль — 6 г».
  String get excludedSummary => excludedItems
      .map((item) => '${item.displayName} — ${item.quantityLabel}')
      .join(', ');
}

/// Суммирует ингредиенты всех блюд заказа: нетто на 1 порцию × кол-во порций,
/// затем перевод в закупочный вес брутто по коэффициенту отхода продукта.
PurchaseList buildPurchaseList(BanquetOrder order) {
  final db = DatabaseService.instance;
  final eventDate = order.eventDate;
  final recipes = {for (final r in db.getRecipes()) r.id: r};
  final products = {for (final p in db.getProducts()) p.id: p};

  final acc = <String, ({
    String name,
    String category,
    bool excluded,
    ProductUnit unit,
    double gross,
    double priceKg,
    double pieceWeight,
  })>{};
  var missing = 0;

  for (final dish in order.dishes) {
    final recipe = recipes[dish.recipeId];
    if (recipe == null) {
      missing++;
      continue;
    }
    final portions = dish.portions.isFinite && dish.portions > 0
        ? dish.portions
        : 0.0;
    for (final ing in resolveRecipeIngredients(recipe, recipes)) {
      final product = products[ing.productId];
      final nettoTotal = ing.nettoGrams * portions;
      var gross =
          product?.grossFromNettoFor(nettoTotal, eventDate) ?? nettoTotal;
      if (!gross.isFinite || gross < 0) gross = 0;
      final prev = acc[ing.productId];
      final priceKg = product?.pricePerKgGross ?? 0;
      final pieceWeight = product?.grossWeight ?? 0;
      acc[ing.productId] = (
        name: product?.name ?? ing.productName,
        category: product?.category ?? Product.defaultCategory,
        excluded: product?.isExcludedFromPurchase ?? false,
        unit: product?.unit ?? ProductUnit.kilogram,
        gross: (prev?.gross ?? 0) + gross,
        priceKg: priceKg.isFinite && priceKg > 0 ? priceKg : 0,
        pieceWeight:
            pieceWeight.isFinite && pieceWeight > 0 ? pieceWeight : 0.0,
      );
    }
  }

  final allItems = acc.entries
      .map((e) => PurchaseItem(
            productId: e.key,
            name: e.value.name,
            category: e.value.category,
            unit: e.value.unit,
            grossGrams: e.value.gross,
            pricePerKgGross: e.value.priceKg,
            pieceWeight: e.value.pieceWeight,
          ))
      .toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  final items = <PurchaseItem>[];
  final excludedItems = <PurchaseItem>[];
  for (final item in allItems) {
    if (acc[item.productId]!.excluded) {
      excludedItems.add(item);
    } else {
      items.add(item);
    }
  }

  return PurchaseList(
    items: items,
    excludedItems: excludedItems,
    missingRecipeDishes: missing,
  );
}

/// Аккуратный текст списка закупки для WhatsApp / Telegram.
String purchaseListText(BanquetOrder order, PurchaseList list) {
  final b = StringBuffer()
    ..writeln('СПИСОК ЗАКУПКИ ПРОДУКТОВ')
    ..writeln('Заказчик: ${order.customer}')
    ..writeln('Дата: ${AppFormats.date(order.eventDate)} · ${AppFormats.guests(order.guestCount)}')
    ..writeln();
  var number = 1;
  for (final group in list.groups) {
    b.writeln('— ${group.title} —');
    for (final item in group.items) {
      final cost = item.hasPrice ? AppFormats.money(item.cost) : 'цена не указана';
      b.writeln('$number. ${item.displayName} — ${item.quantityLabel} — $cost');
      number++;
    }
    b.writeln();
  }
  b.writeln('Итого: ${AppFormats.money(list.totalCost)}');
  if (list.noPriceCount > 0) {
    b.writeln('Позиций без цены: ${list.noPriceCount} — уточните стоимость.');
  }
  if (list.missingRecipeDishes > 0) {
    b.writeln('Внимание: блюд без ТТК в книге: ${list.missingRecipeDishes} — их ингредиенты не учтены.');
  }
  if (list.excludedItems.isNotEmpty) {
    b.writeln(
      'Базовые расходники (не включены в закуп): ${list.excludedSummary}.',
    );
  }
  return b.toString();
}
