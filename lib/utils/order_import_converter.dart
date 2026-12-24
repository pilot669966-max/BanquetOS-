import '../models/app_settings.dart';
import '../models/banquet_order.dart';
import '../models/order_import_draft.dart';
import '../models/product.dart';
import '../models/recipe.dart';
import 'dish_recipe_matcher.dart';
import 'recipe_resolver.dart';

/// Собирает несохранённый заказ-черновик из результата импорта.
BanquetOrder buildOrderDraftFromImport({
  required String id,
  required OrderImportDraft draft,
  required List<Recipe> recipes,
  required List<Product> products,
  required AppSettings settings,
  DateTime? now,
}) {
  final recipesById = {for (final r in recipes) r.id: r};
  final productsById = {for (final p in products) p.id: p};
  final date = now ?? DateTime.now();

  final dishes = <OrderDish>[];
  for (final item in draft.dishes) {
    final name = item.name.trim();
    if (name.isEmpty) continue;

    Recipe? recipe;
    final recipeId = item.recipeId;
    if (recipeId != null && recipeId.trim().isNotEmpty) {
      recipe = recipesById[recipeId];
    } else {
      recipe = matchRecipeByName(name, recipes);
    }

    final guestCount = draft.guestCount ?? 0;
    final rawPortions = item.portions;
    final portions = rawPortions != null && rawPortions.isFinite && rawPortions > 0
        ? rawPortions
        : (guestCount > 0 ? guestCount.toDouble() : 1.0);

    final double yieldGrams;
    if (recipe != null) {
      yieldGrams = recipe.outputWeightGrams;
    } else {
      final rawYield = item.yieldGrams;
      yieldGrams =
          rawYield != null && rawYield.isFinite && rawYield > 0 ? rawYield : 0;
    }

    double pricePerPortion;
    final rawPrice = item.pricePerPortion;
    if (rawPrice != null && rawPrice.isFinite && rawPrice >= 0) {
      pricePerPortion = rawPrice;
    } else if (recipe != null && recipe.salePrice > 0) {
      pricePerPortion = recipe.salePrice;
    } else if (recipe != null) {
      final cost = recipeCostPerPortion(recipe, recipesById, productsById, date);
      pricePerPortion = settings.salePriceFromCost(
        cost,
        category: recipe.category,
      );
    } else {
      pricePerPortion = 0;
    }

    dishes.add(OrderDish(
      recipeId: recipe?.id ?? 'custom:${item.id}',
      dishName: recipe?.name ?? name,
      yieldGrams: yieldGrams.isFinite ? yieldGrams : 0,
      portions: portions,
      pricePerPortion: pricePerPortion.isFinite ? pricePerPortion : 0,
      note: item.note.trim(),
    ));
  }

  final guestCount = draft.guestCount;
  return BanquetOrder(
    id: id,
    customer: draft.customer?.trim() ?? '',
    guestCount: guestCount != null && guestCount > 0 ? guestCount : 0,
    eventDate: draft.eventDate ?? now ?? DateTime.now(),
    status: OrderStatus.newOrder,
    dishes: dishes,
    comment: draft.comment,
  );
}
