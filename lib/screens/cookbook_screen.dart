import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/product.dart';
import '../models/recipe.dart';
import '../theme/app_theme.dart';
import '../theme/app_text_styles.dart';
import '../utils/formatters.dart';
import '../utils/recipe_resolver.dart';
import '../widgets/banquet_pattern_background.dart';
import '../widgets/empty_state_cta.dart';
import 'import/recipe_file_import_screen.dart';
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
  bool _needsReviewOnly = false;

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

  /// Пакетный импорт рецептов из файлов: изображения, PDF и TXT.
  Future<void> _openRecipeFileImport() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const RecipeFileImportScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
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
                const SizedBox(height: 6),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _openRecipeFileImport,
                    icon: const Icon(LucideIcons.fileUp, size: 16),
                    label: const Text('Импортировать рецепты из файлов'),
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
                            selected: selected == null && !_needsReviewOnly,
                            onSelected: () => setState(() {
                              _category = null;
                              _needsReviewOnly = false;
                            }),
                          ),
                          const SizedBox(width: 6),
                          _CategoryChip(
                            label: 'Требуют пересмотра',
                            selected: _needsReviewOnly,
                            onSelected: () => setState(
                              () => _needsReviewOnly = !_needsReviewOnly,
                            ),
                          ),
                          for (final category in categories) ...[
                            const SizedBox(width: 6),
                            _CategoryChip(
                              label: category,
                              selected: selected == category,
                              onSelected: () => setState(() {
                                _category =
                                    selected == category ? null : category;
                                _needsReviewOnly = false;
                              }),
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
                  if (_needsReviewOnly && !r.needsPriceReview) return false;
                  if (filterCategory != null && r.category != filterCategory) {
                    return false;
                  }
                  if (_query.isEmpty) return true;
                  return r.name.toLowerCase().contains(_query);
                }).toList();
                if (recipes.isEmpty) {
                  return _EmptyCookbook(
                    hasFilter: _query.isNotEmpty ||
                        filterCategory != null ||
                        _needsReviewOnly,
                    onCreate: () => _openRecipeForm(),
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
    final c = AppThemeColors.of(context);
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      selectedColor: c.accent,
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: selected ? c.onAccent : c.textPrimary,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusBadge),
        side: selected
            ? BorderSide.none
            : BorderSide(color: c.cardBorder, width: 1),
      ),
      onSelected: (_) => onSelected(),
    );
  }
}

class _EmptyCookbook extends StatelessWidget {
  const _EmptyCookbook({required this.hasFilter, required this.onCreate});

  final bool hasFilter;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return EmptyStateCta(
      icon: hasFilter ? LucideIcons.searchX : LucideIcons.bookOpen,
      title: hasFilter ? 'Ничего не найдено' : 'Кулинарная книга пуста',
      message: hasFilter
          ? 'Проверьте название или сбросьте фильтр категорий.'
          : 'Добавьте первый рецепт — из него можно собрать меню банкета.',
      actionLabel: hasFilter ? null : 'Добавить рецепт',
      actionIcon: LucideIcons.plus,
      onAction: hasFilter ? null : onCreate,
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

  /// Текущий фудкост блюда, % от продажной цены.
  double get _foodCostPercent {
    final sale = recipe.salePrice;
    if (!sale.isFinite || sale <= 0) return 0;
    final value = _cost / sale * 100;
    return value.isFinite ? value : 0;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Container(
      decoration: cardShadowDecoration(),
      child: Material(
        color: c.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusCard),
          side: BorderSide(color: c.cardBorder, width: 1),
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
                          child: AppTheme.categoryBadgeWidget(recipe.category),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Выход ${AppFormats.number(recipe.outputWeightGrams)} г',
                          softWrap: false,
                          maxLines: 1,
                          style: AppTextStyles.weightAndMacros.copyWith(
                            color: c.textSecondary,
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
                      style: AppTextStyles.priceLarge.copyWith(
                        fontSize: 15,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Себест. ${AppFormats.money(_cost)}',
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.weightAndMacros.copyWith(
                        color: c.textSecondary,
                      ),
                    ),
                    if (recipe.needsPriceReview) ...[
                      const SizedBox(height: 3),
                      Builder(
                        builder: (_) {
                          final threshold = DatabaseService
                              .instance
                              .getSettings()
                              .maxFoodCostPercent;
                          final critical = _foodCostPercent > threshold;
                          final color = critical
                              ? c.danger
                              : c.accentWarm;
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'Фудкост ${AppFormats.number(_foodCostPercent, decimals: 1)}% ↑',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: color,
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }
}
