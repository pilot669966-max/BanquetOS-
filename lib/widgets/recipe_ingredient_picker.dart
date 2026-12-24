import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/product.dart';
import '../models/recipe.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/recipe_resolver.dart';

/// Результат выбора ингредиента: обычный продукт или полуфабрикат (П/Ф).
class RecipeIngredientPick {
  const RecipeIngredientPick.product(Product this.product) : subRecipe = null;

  const RecipeIngredientPick.subRecipe(Recipe this.subRecipe) : product = null;

  final Product? product;
  final Recipe? subRecipe;
}

/// BottomSheet выбора ингредиента: продукты справочника и полуфабрикаты.
/// Полуфабрикаты с циклом или превышением глубины вложенности скрыты.
Future<RecipeIngredientPick?> showRecipeIngredientPicker(
  BuildContext context, {
  required Recipe? currentRecipe,
  List<String> quickNames = const [],
}) {
  return showModalBottomSheet<RecipeIngredientPick>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _RecipeIngredientPickerSheet(
      currentRecipe: currentRecipe,
      quickNames: quickNames,
    ),
  );
}

class _RecipeIngredientPickerSheet extends StatefulWidget {
  const _RecipeIngredientPickerSheet({
    required this.currentRecipe,
    required this.quickNames,
  });

  final Recipe? currentRecipe;
  final List<String> quickNames;

  @override
  State<_RecipeIngredientPickerSheet> createState() =>
      _RecipeIngredientPickerSheetState();
}

class _RecipeIngredientPickerSheetState
    extends State<_RecipeIngredientPickerSheet> {
  late final TextEditingController _searchCtrl;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _searchCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final db = DatabaseService.instance;
    final products = db
        .getProducts()
        .where((p) => _query.isEmpty || p.name.toLowerCase().contains(_query))
        .toList();
    final allRecipes = db.getRecipes();
    final recipeMap = {for (final r in allRecipes) r.id: r};
    final subRecipes = allRecipes
        .where((r) =>
            r.isSemiFinished &&
            (_query.isEmpty || r.name.toLowerCase().contains(_query)) &&
            canAddSubRecipe(
              currentRecipe: widget.currentRecipe,
              candidate: r,
              recipes: recipeMap,
            ))
        .toList();
    final quick = <Product>[];
    if (_query.isEmpty) {
      for (final name in widget.quickNames) {
        final p =
            db.findProductByCanonicalName(name) ?? db.findProductByName(name);
        if (p != null && quick.every((e) => e.id != p.id)) quick.add(p);
      }
    }
    final isEmpty = products.isEmpty && quick.isEmpty && subRecipes.isEmpty;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: TextField(
                controller: _searchCtrl,
                autofocus: false,
                textInputAction: TextInputAction.search,
                onChanged: (value) =>
                    setState(() => _query = value.trim().toLowerCase()),
                decoration: InputDecoration(
                  hintText: 'Поиск продукта или полуфабриката',
                  prefixIcon: const Icon(LucideIcons.search, size: 18),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Очистить',
                          icon: const Icon(LucideIcons.x, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        ),
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: isEmpty
                  ? Center(
                      child: Text(
                        'Ничего не найдено',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      children: [
                        if (quick.isNotEmpty) ...[
                          _header(context, 'Варианты для уточнения'),
                          ...quick.map((p) => _productTile(context, p)),
                          const Divider(height: 1),
                        ],
                        if (products.isNotEmpty) ...[
                          _header(context, 'Продукты'),
                          ...products.map((p) => _productTile(context, p)),
                        ],
                        if (subRecipes.isNotEmpty) ...[
                          if (products.isNotEmpty) const Divider(height: 1),
                          _header(context, 'Полуфабрикаты (П/Ф)'),
                          ...subRecipes.map((r) => _subRecipeTile(context, r)),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, String title) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Text(
        title,
        style: theme.textTheme.bodySmall!.copyWith(
          fontWeight: FontWeight.w700,
          color: c.accent,
        ),
      ),
    );
  }

  Widget _productTile(BuildContext context, Product p) {
    final now = DateTime.now();
    final pricePerKgNetto = p.pricePerKgNettoFor(now);
    final wastePercent = p.wastePercentFor(now);
    return ListTile(
      title: Text(
        p.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        'Нетто-кг: ${AppFormats.money(pricePerKgNetto)} · '
        'Отход ${AppFormats.percent(wastePercent)}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTheme.number(Theme.of(context).textTheme.bodySmall!)
            .copyWith(fontSize: 12.5),
      ),
      onTap: () => Navigator.of(context)
          .pop(RecipeIngredientPick.product(p)),
    );
  }

  Widget _subRecipeTile(BuildContext context, Recipe r) {
    final c = AppThemeColors.of(context);
    return ListTile(
      leading: Icon(
        LucideIcons.chefHat,
        size: 20,
        color: c.textSecondary,
      ),
      title: Text(
        r.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        'П/Ф · выход ${AppFormats.grams(r.outputWeightGrams)}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTheme.number(Theme.of(context).textTheme.bodySmall!)
            .copyWith(fontSize: 12.5),
      ),
      onTap: () => Navigator.of(context)
          .pop(RecipeIngredientPick.subRecipe(r)),
    );
  }
}
