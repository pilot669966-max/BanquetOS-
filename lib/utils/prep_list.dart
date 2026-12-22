import '../data/database_service.dart';
import '../models/banquet_order.dart';
import '../models/recipe.dart';
import 'formatters.dart';

/// Один пункт чек-листа заготовок.
class PrepTaskItem {
  const PrepTaskItem({
    required this.id,
    required this.title,
    required this.station,
    this.grams = 0,
    this.portions = 0,
    this.totalWeightKg = 0,
    this.isSemiFinished = false,
  });

  /// Стабильный ID для сохранения галочки в заказе.
  final String id;

  final String title;
  final String station;

  /// Требуемый вес заготовки (г) для пунктов П/Ф.
  final double grams;

  /// Количество порций блюда.
  final double portions;

  /// Общий вес блюда (кг).
  final double totalWeightKg;

  final bool isSemiFinished;

  /// Вес с умным форматированием: < 1000 г — в граммах, иначе в кг.
  static String formatGrams(double grams) {
    final value = grams.isFinite && grams > 0 ? grams : 0.0;
    if (value >= 1000) return AppFormats.kg(value / 1000);
    return AppFormats.grams(value);
  }

  /// Подпись количества: вес для заготовки, порции и вес для блюда.
  String get quantityLabel {
    if (isSemiFinished) return formatGrams(grams);
    return '${AppFormats.number(portions)} порц. · '
        '${AppFormats.kg(totalWeightKg)}';
  }
}

/// Группа пунктов чек-листа по цеху/этапу.
class PrepStationGroup {
  const PrepStationGroup({
    required this.station,
    required this.title,
    required this.items,
  });

  final String station;
  final String title;
  final List<PrepTaskItem> items;
}

/// Prep-лист заказа: заготовки (П/Ф) и блюда по цехам, без цен.
class PrepListSummary {
  const PrepListSummary({
    required this.prepItems,
    required this.stationGroups,
    required this.missingRecipeDishes,
  });

  final List<PrepTaskItem> prepItems;
  final List<PrepStationGroup> stationGroups;
  final int missingRecipeDishes;

  List<PrepTaskItem> get allItems => [
        ...prepItems,
        for (final group in stationGroups) ...group.items,
      ];

  bool get isEmpty => allItems.isEmpty;
}

/// Собирает prep-лист заказа по рецептам из локальной БД.
PrepListSummary buildPrepListSummary(BanquetOrder order) {
  final db = DatabaseService.instance;
  final recipes = {for (final r in db.getRecipes()) r.id: r};

  // Суммирование полуфабрикатов: recipeId -> требуемый вес (г).
  final prepAcc = <String, ({String name, double grams})>{};
  final dishItemsByStation = <String, List<PrepTaskItem>>{
    for (final station in [kStationCold, kStationHot, kStationPlating])
      station: <PrepTaskItem>[],
  };
  var missing = 0;

  void collectPrep(
    Recipe recipe,
    double factor, {
    required Set<String> chain,
    required int depth,
  }) {
    for (final ing in recipe.ingredients) {
      if (!ing.isSubRecipe) continue;
      final subId = ing.subRecipeId!;
      final sub = recipes[subId];
      if (sub == null) continue;
      final netto = ing.nettoGrams.isFinite && ing.nettoGrams > 0
          ? ing.nettoGrams
          : 0.0;
      if (netto <= 0) continue;
      final required = netto * factor;
      if (!required.isFinite || required <= 0) continue;
      if (sub.isSemiFinished) {
        final prev = prepAcc[subId];
        prepAcc[subId] = (
          name: sub.name,
          grams: (prev?.grams ?? 0) + required,
        );
      }
      if (depth >= kMaxPrepNestingDepth || chain.contains(subId)) continue;
      final output = sub.finalOutputWeight;
      if (!output.isFinite || output <= 0) continue;
      final nestedFactor = factor * (netto / output);
      if (!nestedFactor.isFinite || nestedFactor <= 0) continue;
      collectPrep(
        sub,
        nestedFactor,
        chain: {...chain, subId},
        depth: depth + 1,
      );
    }
  }

  for (var i = 0; i < order.dishes.length; i++) {
    final dish = order.dishes[i];
    final recipe = recipes[dish.recipeId];
    if (recipe == null) {
      missing++;
      continue;
    }
    final portions =
        dish.portions.isFinite && dish.portions > 0 ? dish.portions : 0.0;

    if (recipe.isSemiFinished) {
      final unit = recipe.outputWeightGrams > 0
          ? recipe.outputWeightGrams
          : recipe.totalNettoGrams;
      final weight = unit * portions;
      if (weight.isFinite && weight > 0) {
        final prev = prepAcc[recipe.id];
        prepAcc[recipe.id] = (
          name: recipe.name,
          grams: (prev?.grams ?? 0) + weight,
        );
      }
    }
    collectPrep(recipe, portions, chain: {recipe.id}, depth: 0);

    // П/Ф уже попал в блок заготовок; в блоках цехов показываем только блюда.
    if (recipe.isSemiFinished) continue;

    final station = normalizeKitchenStation(recipe.kitchenStation);
    final groupStation = dishItemsByStation.containsKey(station)
        ? station
        : kDefaultKitchenStation;
    dishItemsByStation[groupStation]!.add(
      PrepTaskItem(
        id: 'dish:${dish.recipeId}:$i',
        title: dish.dishName.trim().isEmpty
            ? recipe.name
            : dish.dishName.trim(),
        station: groupStation,
        portions: portions,
        totalWeightKg: dish.totalWeightKg,
      ),
    );
  }

  final prepItems = prepAcc.entries
      .map(
        (e) => PrepTaskItem(
          id: 'prep:${e.key}',
          title: e.value.name.trim().isEmpty ? 'Полуфабрикат' : e.value.name.trim(),
          station: kStationPrep24h,
          grams: e.value.grams,
          isSemiFinished: true,
        ),
      )
      .toList()
    ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

  final stationGroups = <PrepStationGroup>[];
  for (final station in [kStationCold, kStationHot, kStationPlating]) {
    final items = dishItemsByStation[station]!;
    if (items.isEmpty) continue;
    stationGroups.add(
      PrepStationGroup(
        station: station,
        title: kKitchenStationLabels[station] ?? station,
        items: items,
      ),
    );
  }

  return PrepListSummary(
    prepItems: prepItems,
    stationGroups: stationGroups,
    missingRecipeDishes: missing,
  );
}

/// Максимальная глубина вложенности П/Ф при сборе заготовок.
const int kMaxPrepNestingDepth = 3;
