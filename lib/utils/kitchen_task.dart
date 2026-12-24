import '../data/database_service.dart';
import '../models/app_settings.dart';
import '../models/banquet_order.dart';
import 'banquet_estimate.dart' show buildCompanyTextHeader;
import 'formatters.dart';
import 'recipe_resolver.dart';

/// Строка сводной раскладки ингредиентов для кухни (нетто на весь банкет).
class KitchenIngredientLine {
  const KitchenIngredientLine({
    required this.productId,
    required this.name,
    required this.nettoGrams,
  });

  final String productId;
  final String name;
  final double nettoGrams;

  String get displayName => capitalizeFirst(name);

  String get quantityLabel {
    final grams = nettoGrams.isFinite && nettoGrams > 0 ? nettoGrams : 0.0;
    if (grams >= 1000) return AppFormats.kg(grams / 1000);
    return AppFormats.grams(grams);
  }
}

/// Сводка задания для кухни: блюда берутся из заказа, ингредиенты —
/// из ТТК с суммированием нетто на все порции.
class KitchenTaskSummary {
  const KitchenTaskSummary({
    required this.ingredients,
    required this.missingRecipeDishes,
  });

  final List<KitchenIngredientLine> ingredients;
  final int missingRecipeDishes;

  /// Итоговая раскладка в виде текста: «Ингредиент — 1,5 кг».
  String get ingredientsSummary => ingredients
      .map((line) => '${line.displayName} — ${line.quantityLabel}')
      .join('\n');
}

KitchenTaskSummary buildKitchenTaskSummary(BanquetOrder order) {
  final db = DatabaseService.instance;
  final recipes = {for (final r in db.getRecipes()) r.id: r};
  final products = {for (final p in db.getProducts()) p.id: p};

  final acc = <String, ({String name, double netto})>{};
  var missing = 0;

  for (final dish in order.dishes) {
    final recipe = recipes[dish.recipeId];
    if (recipe == null) {
      missing++;
      continue;
    }
    final portions =
        dish.portions.isFinite && dish.portions > 0 ? dish.portions : 0.0;
    for (final ing in resolveRecipeIngredients(recipe, recipes)) {
      final netto =
          ing.nettoGrams.isFinite && ing.nettoGrams > 0 ? ing.nettoGrams : 0.0;
      final prev = acc[ing.productId];
      acc[ing.productId] = (
        name: products[ing.productId]?.name ?? ing.productName,
        netto: (prev?.netto ?? 0) + netto * portions,
      );
    }
  }

  final ingredients = acc.entries
      .map(
        (e) => KitchenIngredientLine(
          productId: e.key,
          name: e.value.name,
          nettoGrams: e.value.netto,
        ),
      )
      .toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  return KitchenTaskSummary(
    ingredients: ingredients,
    missingRecipeDishes: missing,
  );
}

/// Текст задания для кухни (WhatsApp / Telegram).
/// Без денежных сумм, наценок и контактов заказчика.
String buildKitchenTaskText(
  BanquetOrder order, {
  KitchenTaskSummary? summary,
  AppSettings? settings,
}) {
  final data = summary ?? buildKitchenTaskSummary(order);
  final b = StringBuffer();
  for (final line in buildCompanyTextHeader(settings)) {
    b.writeln(line);
  }
  b
    ..writeln('ЗАДАНИЕ ДЛЯ КУХНИ')
    ..writeln('Дата: ${AppFormats.date(order.eventDate)} · ${AppFormats.guests(order.guestCount)}')
    ..writeln();

  if (order.dishes.isEmpty) {
    b.writeln('Блюда не добавлены.');
  } else {
    b.writeln('БЛЮДА:');
    for (var i = 0; i < order.dishes.length; i++) {
      final dish = order.dishes[i];
      final name =
          dish.dishName.trim().isEmpty ? 'Блюдо без названия' : dish.dishName.trim();
      b.writeln(
        '${i + 1}. $name — ${AppFormats.number(dish.portions)} порц. · '
        'вес ${AppFormats.kg(dish.totalWeightKg)}',
      );
    }
    b
      ..writeln()
      ..writeln('Общий вес банкета: ${AppFormats.kg(order.totalWeightKg)}');
  }

  b
    ..writeln()
    ..writeln('РАСКЛАДКА ИНГРЕДИЕНТОВ (нетто):');
  if (data.ingredients.isEmpty) {
    b.writeln('Нет данных по ингредиентам.');
  } else {
    for (final line in data.ingredients) {
      b.writeln('• ${line.displayName} — ${line.quantityLabel}');
    }
  }
  if (data.missingRecipeDishes > 0) {
    b.writeln(
      'Внимание: блюд без ТТК в книге: ${data.missingRecipeDishes} — их состав не учтён.',
    );
  }

  return b.toString();
}
