import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/product.dart';
import '../models/recipe.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/recipe_resolver.dart';
import 'recipe_edit_screen.dart';
import 'scanner/recipe_scan_screen.dart';

/// Экран 2: «Кулинарная книга» — список рецептов / ТТК с поиском
/// и фильтром по категориям (SPEC.md, этап 3).
class CookbookScreen extends StatefulWidget {
  const CookbookScreen({super.key});

  @override
  State<CookbookScreen> createState() => _CookbookScreenState();
}

class _CookbookScreenState extends State<CookbookScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String? _category;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openRecipeForm([Recipe? recipe]) async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => RecipeEditScreen(recipe: recipe)),
    );
    if (!mounted || result == null) return;
    final message = result == 'deleted'
        ? 'Рецепт удалён'
        : (recipe == null ? 'Рецепт добавлен' : 'Рецепт сохранён');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// Добавление рецепта сканером: фото -> ИИ -> предпросмотр ТТК -> сохранение.
  Future<void> _openRecipeScanner() async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const RecipeScanScreen()),
    );
    if (!mounted || result == null) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Кулинарная книга')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Column(
              children: [
                TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Поиск по названию блюда',
                    prefixIcon: const Icon(LucideIcons.search, size: 18),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Очистить',
                            icon: const Icon(LucideIcons.x, size: 18),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                          ),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () => _openRecipeForm(),
                    icon: const Icon(LucideIcons.plus, size: 18),
                    label: const Text('Добавить рецепт'),
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _openRecipeScanner,
                    icon: const Icon(LucideIcons.scanLine, size: 16),
                    label: const Text('Добавить рецепт сканером'),
                  ),
                ),
                const SizedBox(height: 8),
                ListenableBuilder(
                  listenable: DatabaseService.instance,
                  builder: (context, _) {
                    final categories =
                        DatabaseService.instance.getSettings().recipeCategories;
                    final selected =
                        categories.contains(_category) ? _category : null;
                    return SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          _CategoryChip(
                            label: 'Все',
                            selected: selected == null,
                            onSelected: () => setState(() => _category = null),
                          ),
                          for (final category in categories) ...[
                            const SizedBox(width: 6),
                            _CategoryChip(
                              label: category,
                              selected: selected == category,
                              onSelected: () => setState(
                                () => _category = selected == category ? null : category,
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListenableBuilder(
              listenable: DatabaseService.instance,
              builder: (context, _) {
                final db = DatabaseService.instance;
                final categories = db.getSettings().recipeCategories;
                final filterCategory =
                    categories.contains(_category) ? _category : null;
                final products = {for (final p in db.getProducts()) p.id: p};
                final allRecipes = db.getRecipes();
                final recipeMap = {for (final r in allRecipes) r.id: r};
                final recipes = allRecipes.where((r) {
                  if (filterCategory != null && r.category != filterCategory) {
                    return false;
                  }
                  if (_query.isEmpty) return true;
                  return r.name.toLowerCase().contains(_query);
                }).toList();
                if (recipes.isEmpty) {
                  return _EmptyCookbook(
                    hasFilter: _query.isNotEmpty || filterCategory != null,
                  );
                }
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                      child: Row(
                        children: [
                          Text(
                            'Найдено: ${recipes.length}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
                        itemCount: recipes.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (context, index) => _RecipeRow(
                          recipe: recipes[index],
                          products: products,
                          recipes: recipeMap,
                          onTap: () => _openRecipeForm(recipes[index]),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Пилюля-фильтр категории.
class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      selectedColor: AppColors.accent,
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: selected ? AppColors.card : AppColors.textPrimary,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusBadge),
        side: selected ? BorderSide.none : kCardBorderSide,
      ),
      onSelected: (_) => onSelected(),
    );
  }
}

class _EmptyCookbook extends StatelessWidget {
  const _EmptyCookbook({required this.hasFilter});

  final bool hasFilter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(LucideIcons.bookOpen, size: 40, color: AppColors.textSecondary),
            const SizedBox(height: 8),
            Text(
              hasFilter ? 'Ничего не найдено' : 'Кулинарная книга пуста',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              hasFilter
                  ? 'Проверьте название или сбросьте фильтр категорий.'
                  : 'Нажмите «Добавить рецепт», чтобы создать первую ТТК.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

/// Компактная строка рецепта: название, категория, выход и цены справа.
class _RecipeRow extends StatelessWidget {
  const _RecipeRow({
    required this.recipe,
    required this.products,
    required this.recipes,
    required this.onTap,
  });

  final Recipe recipe;
  final Map<String, Product> products;
  final Map<String, Recipe> recipes;
  final VoidCallback onTap;

  /// Себестоимость 1 порции по текущим ценам продуктов.
  double get _cost => recipeCostPerPortion(
        recipe,
        recipes,
        products,
        DateTime.now(),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall!;
    return Material(
      color: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusCard),
        side: kCardBorderSide,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadiusCard),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      recipe.name.isEmpty ? 'Без названия' : recipe.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium!.copyWith(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.background,
                              borderRadius: BorderRadius.circular(kRadiusBadge),
                              border: Border.fromBorderSide(kCardBorderSide),
                            ),
                            child: Text(
                              recipe.category,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Выход ${AppFormats.number(recipe.outputWeightGrams)} г · '
                            '${recipe.ingredients.length} ингр.',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.number(small).copyWith(fontSize: 12.5),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 120,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      AppFormats.money(recipe.salePrice),
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.number(
                        theme.textTheme.bodyMedium!,
                        bold: true,
                      ).copyWith(fontSize: 13),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      'Себест. ${AppFormats.money(_cost)}',
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.number(small).copyWith(fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
