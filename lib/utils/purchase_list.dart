import '../data/database_service.dart';
import '../models/banquet_order.dart';
import '../models/product.dart';
import 'formatters.dart';

/// Сводная позиция закупки: ингредиент, просуммированный по всем блюдам
/// заказа с учётом кол-ва порций и коэффициента отхода (нетто -> брутто).
class PurchaseItem {
  PurchaseItem({
    required this.productId,
    required this.name,
    required this.unit,
    required this.grossGrams,
    required this.pricePerKgGross,
    required this.pieceWeight,
  });

  final String productId;
  final String name;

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

  /// Количество с единицей, например «12,5 кг» или «3 шт».
  String get quantityLabel =>
      '${AppFormats.number(quantity, decimals: unit == ProductUnit.piece ? 1 : 3)} $unitLabel';
}

/// Список закупки по заказу.
class PurchaseList {
  PurchaseList({required this.items, required this.missingRecipeDishes});

  final List<PurchaseItem> items;

  /// Кол-во блюд заказа, чьи ТТК удалены из книги: ингредиенты не учтены.
  final int missingRecipeDishes;

  /// Итоговая сумма закупки (BYN) по позициям с указанной ценой.
  double get totalCost => items.fold(0, (sum, item) => sum + item.cost);

  int get noPriceCount => items.where((item) => !item.hasPrice).length;
}

/// Суммирует ингредиенты всех блюд заказа: нетто на 1 порцию × кол-во порций,
/// затем перевод в закупочный вес брутто по коэффициенту отхода продукта.
PurchaseList buildPurchaseList(BanquetOrder order) {
  final db = DatabaseService.instance;
  final eventDate = order.eventDate;
  final recipes = {for (final r in db.getRecipes()) r.id: r};
  final products = {for (final p in db.getProducts()) p.id: p};

  final acc = <String, ({String name, ProductUnit unit, double gross, double priceKg, double pieceWeight})>{};
  var missing = 0;

  for (final dish in order.dishes) {
    final recipe = recipes[dish.recipeId];
    if (recipe == null) {
      missing++;
      continue;
    }
    for (final ing in recipe.ingredients) {
      final product = products[ing.productId];
      final netto = ing.nettoGrams.isFinite && ing.nettoGrams > 0
          ? ing.nettoGrams
          : 0.0;
      final portions = dish.portions.isFinite && dish.portions > 0
          ? dish.portions
          : 0.0;
      final nettoTotal = netto * portions;
      var gross =
          product?.grossFromNettoFor(nettoTotal, eventDate) ?? nettoTotal;
      if (!gross.isFinite || gross < 0) gross = 0;
      final prev = acc[ing.productId];
      final priceKg = product?.pricePerKgGross ?? 0;
      final pieceWeight = product?.grossWeight ?? 0;
      acc[ing.productId] = (
        name: product?.name ?? ing.productName,
        unit: product?.unit ?? ProductUnit.kilogram,
        gross: (prev?.gross ?? 0) + gross,
        priceKg: priceKg.isFinite && priceKg > 0 ? priceKg : 0,
        pieceWeight:
            pieceWeight.isFinite && pieceWeight > 0 ? pieceWeight : 0.0,
      );
    }
  }

  final items = acc.entries
      .map((e) => PurchaseItem(
            productId: e.key,
            name: e.value.name,
            unit: e.value.unit,
            grossGrams: e.value.gross,
            pricePerKgGross: e.value.priceKg,
            pieceWeight: e.value.pieceWeight,
          ))
      .toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  return PurchaseList(items: items, missingRecipeDishes: missing);
}

/// Аккуратный текст списка закупки для WhatsApp / Telegram.
String purchaseListText(BanquetOrder order, PurchaseList list) {
  final b = StringBuffer()
    ..writeln('СПИСОК ЗАКУПКИ ПРОДУКТОВ')
    ..writeln('Заказчик: ${order.customer}')
    ..writeln('Дата: ${AppFormats.date(order.eventDate)} · ${AppFormats.guests(order.guestCount)}')
    ..writeln();
  for (var i = 0; i < list.items.length; i++) {
    final item = list.items[i];
    final cost = item.hasPrice ? AppFormats.money(item.cost) : 'цена не указана';
    b.writeln('${i + 1}. ${item.name} — ${item.quantityLabel} — $cost');
  }
  b
    ..writeln()
    ..writeln('Итого: ${AppFormats.money(list.totalCost)}');
  if (list.noPriceCount > 0) {
    b.writeln('Позиций без цены: ${list.noPriceCount} — уточните стоимость.');
  }
  if (list.missingRecipeDishes > 0) {
    b.writeln('Внимание: блюд без ТТК в книге: ${list.missingRecipeDishes} — их ингредиенты не учтены.');
  }
  return b.toString();
}
