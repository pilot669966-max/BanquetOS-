import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/app_settings.dart';
import '../models/product.dart';
import '../models/recipe.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/category_manager_sheet.dart';
import '../widgets/product_picker.dart';

/// Экран 2.1: «Карточка блюда (ТТК)» — просмотр, создание и редактирование.
/// Живой авторасчёт брутто, себестоимости, продажной цены и КБЖУ.
class RecipeEditScreen extends StatefulWidget {
  const RecipeEditScreen({super.key, this.recipe});

  final Recipe? recipe;

  @override
  State<RecipeEditScreen> createState() => _RecipeEditScreenState();
}

/// Ингредиент в форме: продукт + контроллер веса брутто (г).
class _IngredientDraft {
  _IngredientDraft({
    required this.product,
    double netto = 0,
    this.rawName,
    this.needsClarification = false,
    this.candidates = const [],
  }) : grossCtrl = TextEditingController(
          text: netto == 0
              ? ''
              : _formatNumber(product.grossFromNettoFor(netto, DateTime.now())),
        );

  Product product;
  final TextEditingController grossCtrl;

  /// Исходное название до нормализации (для повторного сопоставления).
  final String? rawName;

  /// Требует уточнения (омоним или продукт не найден в справочнике).
  bool needsClarification;

  /// Канонические варианты для быстрого уточнения.
  List<String> candidates;

  double get gross => parseDecimal(grossCtrl.text) ?? 0;

  /// Нетто рассчитывается из брутто по сезонному проценту отхода продукта.
  double get netto => product.nettoFromGrossFor(gross, DateTime.now());

  void dispose() => grossCtrl.dispose();

  static String _formatNumber(double value) {
    if (!value.isFinite) return '';
    if (value == value.roundToDouble()) return value.toStringAsFixed(0);
    return value.toString().replaceAll('.', ',');
  }
}

class _RecipeEditScreenState extends State<RecipeEditScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameCtrl;
  late final TextEditingController _yieldCtrl;
  late final TextEditingController _markupCtrl;
  late final TextEditingController _descriptionCtrl;

  late String _category;
  final List<_IngredientDraft> _ingredients = [];
  bool _saving = false;

  bool get _isEditing => widget.recipe != null;

  @override
  void initState() {
    super.initState();
    final r = widget.recipe;
    _nameCtrl = TextEditingController(text: r?.name ?? '');
    _yieldCtrl = TextEditingController(
      text: r == null || r.yieldGrams == 0 ? '' : _IngredientDraft._formatNumber(r.yieldGrams),
    );
    _markupCtrl = TextEditingController(
      text: r?.markupPercentOverride == null
          ? ''
          : _IngredientDraft._formatNumber(r!.markupPercentOverride!),
    );
    _descriptionCtrl = TextEditingController(text: r?.description ?? '');
    final db = DatabaseService.instance;
    final categories = db.getSettings().recipeCategories;
    _category = r?.category ?? kDefaultRecipeCategory;
    if (!categories.contains(_category)) {
      _category = categories.isNotEmpty ? categories.first : kDefaultRecipeCategory;
    }

    for (final ing in r?.ingredients ?? <RecipeIngredient>[]) {
      // Продукт мог быть удалён из базы — показываем заглушку с ценой 0.
      final product = db.getProduct(ing.productId) ??
          Product(id: ing.productId, name: ing.productName);
      final draft = _IngredientDraft(
        product: product,
        netto: ing.nettoGrams,
        rawName: ing.rawName,
        needsClarification: ing.needsClarification,
        candidates: ing.candidates,
      );
      draft.grossCtrl.addListener(_recalc);
      _ingredients.add(draft);
    }
  }

  void _recalc() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _yieldCtrl.dispose();
    _markupCtrl.dispose();
    _descriptionCtrl.dispose();
    for (final draft in _ingredients) {
      _disposeDraft(draft);
    }
    super.dispose();
  }

  /// Снимает слушатель авторасчёта и освобождает контроллер черновика.
  void _disposeDraft(_IngredientDraft draft) {
    draft.grossCtrl.removeListener(_recalc);
    draft.dispose();
  }

  // ---------- Живой авторасчёт ----------

  double get _totalNetto =>
      _ingredients.fold(0, (sum, draft) => sum + draft.netto);

  double get _totalGross =>
      _ingredients.fold(0, (sum, draft) => sum + draft.gross);

  /// Себестоимость 1 порции (BYN): нетто (кг) × цена 1 кг нетто.
  double get _cost {
    var total = 0.0;
    for (final draft in _ingredients) {
      final netto = draft.netto;
      if (!netto.isFinite || netto <= 0) continue;
      final price = draft.product.pricePerKgNettoFor(DateTime.now());
      if (!price.isFinite) continue;
      total += price * netto / 1000;
    }
    return total.isFinite ? total : 0;
  }

  /// Выход 1 порции (г): вручную или сумма нетто ингредиентов.
  double get _yield {
    final manual = parseDecimal(_yieldCtrl.text) ?? 0;
    return manual > 0 ? manual : _totalNetto;
  }

  double? get _markupOverride => parseDecimal(_markupCtrl.text);

  /// Категория с подстановкой первой доступной, если текущую удалили.
  String get _activeCategory {
    final categories = DatabaseService.instance.getSettings().recipeCategories;
    if (categories.contains(_category)) return _category;
    return categories.isNotEmpty ? categories.first : kDefaultRecipeCategory;
  }

  /// Действующая наценка (%): индивидуальная -> категория -> базовая.
  double _effectiveMarkup(AppSettings settings, [String? category]) {
    final value = _markupOverride ?? settings.markupFor(category ?? _category);
    return value.isFinite ? value : 0;
  }

  double _salePriceFor(double cost, double markup) {
    final safeCost = cost.isFinite ? cost : 0.0;
    final safeMarkup = markup.isFinite ? markup : 0.0;
    final value = safeCost * (1 + safeMarkup / 100);
    if (value.isFinite) return value;
    return 0;
  }

  /// КБЖУ на 1 порцию: сумма по ингредиентам (нетто г / 100 × КБЖУ на 100 г).
  ({double kcal, double protein, double fat, double carbs}) get _portionKbju {
    var kcal = 0.0, protein = 0.0, fat = 0.0, carbs = 0.0;
    for (final draft in _ingredients) {
      final netto = draft.netto;
      if (!netto.isFinite || netto <= 0) continue;
      final factor = netto / 100;
      kcal += draft.product.kcal * factor;
      protein += draft.product.protein * factor;
      fat += draft.product.fat * factor;
      carbs += draft.product.carbs * factor;
    }
    return (
      kcal: kcal.isFinite ? kcal : 0,
      protein: protein.isFinite ? protein : 0,
      fat: fat.isFinite ? fat : 0,
      carbs: carbs.isFinite ? carbs : 0,
    );
  }

  int get _noPriceCount =>
      _ingredients.where((d) => d.product.hasNoPrice).length;

  // ---------- Ингредиенты ----------

  /// Выбор продукта из базы «Продукты» с живым поиском и быстрыми вариантами.
  Future<Product?> _pickProduct({List<String> candidates = const []}) {
    return showProductPicker(context, quickNames: candidates);
  }

  Future<void> _addIngredient() async {
    final product = await _pickProduct();
    if (product == null || !mounted) return;
    final draft = _IngredientDraft(product: product);
    draft.grossCtrl.addListener(_recalc);
    setState(() => _ingredients.add(draft));
  }

  Future<void> _changeProduct(int index) async {
    if (index < 0 || index >= _ingredients.length) return;
    final draft = _ingredients[index];
    final product = await _pickProduct(candidates: draft.candidates);
    if (product == null || !mounted) return;
    if (!_ingredients.contains(draft)) return;
    setState(() {
      final netto = draft.netto;
      draft.product = product;
      draft.grossCtrl.text = netto <= 0
          ? ''
          : _IngredientDraft._formatNumber(
              product.grossFromNettoFor(netto, DateTime.now()),
            );
      draft.needsClarification = false;
      draft.candidates = const [];
    });
  }

  void _removeIngredient(int index) {
    final draft = _ingredients.removeAt(index);
    _disposeDraft(draft);
    setState(() {});
  }

  // ---------- Сохранение / удаление ----------

  String? _validateNonNegative(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return null;
    final parsed = parseDecimal(text);
    if (parsed == null || parsed < 0) return 'Введите число от 0';
    return null;
  }

  /// Шторка управления категориями блюд.
  Future<void> _openCategoryManager() async {
    final db = DatabaseService.instance;
    final addedCategory = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(kRadiusCard)),
      ),
      builder: (_) => CategoryManagerSheet(
        title: 'Категории блюд',
        categories: db.getSettings().recipeCategories,
        onAdd: (name) async {
          return await db.addRecipeCategory(name);
        },
        onRemove: (name) async {
          await db.removeRecipeCategory(name);
        },
      ),
    );
    if (!mounted) return;
    final categories = db.getSettings().recipeCategories;
    setState(() {
      if (addedCategory != null && categories.contains(addedCategory)) {
        _category = addedCategory;
      } else if (!categories.contains(_category)) {
        _category = categories.isNotEmpty ? categories.first : kDefaultRecipeCategory;
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);

    final settings = DatabaseService.instance.getSettings();
    final category = _activeCategory;
    final markup = _effectiveMarkup(settings, category);
    final rawSale = _salePriceFor(_cost, markup);
    final salePrice = (rawSale * 100).isFinite
        ? (rawSale * 100).roundToDouble() / 100
        : 0.0;

    final existing = widget.recipe;
    final recipe = Recipe(
      id: existing?.id ?? newId(),
      name: _nameCtrl.text.trim(),
      category: category,
      ingredients: [
        for (final draft in _ingredients)
          RecipeIngredient(
            productId: draft.product.id,
            productName: draft.product.name,
            nettoGrams: draft.netto,
            rawName: draft.rawName,
            needsClarification: draft.needsClarification,
            candidates: draft.candidates,
          ),
      ],
      yieldGrams: parseDecimal(_yieldCtrl.text) ?? 0,
      salePrice: salePrice,
      markupPercentOverride: _markupOverride,
      description: _descriptionCtrl.text.trim(),
      createdAt: existing?.createdAt,
    );

    try {
      await DatabaseService.instance.saveRecipe(recipe);
      if (!mounted) return;
      FocusManager.instance.primaryFocus?.unfocus();
      Navigator.of(context).pop('saved');
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось сохранить рецепт')),
      );
    }
  }

  Future<void> _delete() async {
    final existing = widget.recipe;
    if (existing == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить рецепт?'),
        content: Text('«${existing.name}» будет удалён из кулинарной книги.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Отмена'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await DatabaseService.instance.deleteRecipe(existing.id);
    if (!mounted) return;
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop('deleted');
  }

  // ---------- UI ----------

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = DatabaseService.instance.getSettings();
    final recipeCategories = settings.recipeCategories;
    final activeCategory = recipeCategories.contains(_category)
        ? _category
        : (recipeCategories.isNotEmpty ? recipeCategories.first : kDefaultRecipeCategory);
    final markup = _effectiveMarkup(settings, activeCategory);
    final salePrice = _salePriceFor(_cost, markup);
    final portion = _portionKbju;
    final yieldGrams = _yield;
    final per100Factor = yieldGrams > 0 ? 100 / yieldGrams : null;

    final markupSource = _markupOverride != null
        ? 'Индивидуальная наценка блюда'
        : settings.categoryMarkups.containsKey(activeCategory)
            ? 'Наценка категории «$activeCategory»'
            : 'Базовая наценка из настроек';

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? 'Карточка блюда (ТТК)' : 'Новый рецепт'),
      ),
      body: Form(
        key: _formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Section(
                title: 'Основное',
                children: [
                  TextFormField(
                    controller: _nameCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Название блюда',
                      hintText: 'Например, Салат «Цезарь» с курицей',
                    ),
                    validator: (value) =>
                        (value ?? '').trim().isEmpty ? 'Укажите название' : null,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: ValueKey(activeCategory),
                          initialValue: activeCategory,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Категория'),
                          items: [
                            for (final category in recipeCategories)
                              DropdownMenuItem(
                                value: category,
                                child: Text(category, overflow: TextOverflow.ellipsis),
                              ),
                          ],
                          onChanged: (value) {
                            if (value != null) setState(() => _category = value);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 48,
                        height: 48,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            padding: EdgeInsets.zero,
                            backgroundColor: AppColors.card,
                            side: const BorderSide(
                              color: AppColors.cardBorder,
                              width: 1,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(kRadiusButton),
                            ),
                          ),
                          onPressed: _openCategoryManager,
                          child: const Icon(
                            LucideIcons.slidersHorizontal,
                            size: 19,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _Section(
                title: 'Ингредиенты (на 1 порцию)',
                children: [
                  if (_ingredients.isNotEmpty) ...[
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Продукт',
                            style: theme.textTheme.bodySmall!.copyWith(fontSize: 12),
                          ),
                        ),
                        SizedBox(
                          width: 84,
                          child: Text(
                            'Брутто, г',
                            textAlign: TextAlign.right,
                            style: theme.textTheme.bodySmall!.copyWith(fontSize: 12),
                          ),
                        ),
                        SizedBox(
                          width: 76,
                          child: Text(
                            'Нетто, г',
                            textAlign: TextAlign.right,
                            style: theme.textTheme.bodySmall!.copyWith(fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 40),
                      ],
                    ),
                    const SizedBox(height: 4),
                    for (var i = 0; i < _ingredients.length; i++) ...[
                      if (i > 0) const SizedBox(height: 6),
                      _IngredientRow(
                        draft: _ingredients[i],
                        onChangeProduct: () => _changeProduct(i),
                        onRemove: () => _removeIngredient(i),
                        nettoValidator: _validateNonNegative,
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Итого',
                            style: theme.textTheme.bodySmall!.copyWith(
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 84,
                          child: Text(
                            AppFormats.grams(_totalGross),
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.number(theme.textTheme.bodyMedium!, bold: true)
                                .copyWith(fontSize: 13),
                          ),
                        ),
                        SizedBox(
                          width: 76,
                          child: Text(
                            AppFormats.grams(_totalNetto),
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.number(theme.textTheme.bodyMedium!, bold: true)
                                .copyWith(fontSize: 13),
                          ),
                        ),
                        const SizedBox(width: 40),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
                  OutlinedButton.icon(
                    onPressed: _addIngredient,
                    icon: const Icon(LucideIcons.plus, size: 16),
                    label: const Text('Добавить ингредиент'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _Section(
                title: 'Выход и наценка',
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _yieldCtrl,
                          keyboardType:
                              const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: 'Выход 1 порции, г',
                            hintText: 'Пусто — сумма нетто',
                          ),
                          validator: _validateNonNegative,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _markupCtrl,
                          keyboardType:
                              const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: 'Наценка, %',
                            hintText: AppFormats.number(
                              settings.markupFor(_category),
                              decimals: 0,
                            ),
                          ),
                          validator: _validateNonNegative,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$markupSource: ${AppFormats.percent(markup)}',
                    style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _Section(
                title: 'Финансы (авторасчёт)',
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: _CalcCell(
                          label: 'Себестоимость 1 порции',
                          value: AppFormats.money(_cost),
                        ),
                      ),
                      Expanded(
                        child: _CalcCell(
                          label: 'Продажная цена 1 порции',
                          value: AppFormats.money(salePrice),
                          accent: true,
                        ),
                      ),
                    ],
                  ),
                  if (_noPriceCount > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Не указана цена у продуктов: $_noPriceCount — '
                        'себестоимость занижена.',
                        style: theme.textTheme.bodySmall!.copyWith(
                          color: AppColors.accentWarm,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              _Section(
                title: 'КБЖУ (авторасчёт)',
                children: [
                  Row(
                    children: [
                      const Expanded(child: SizedBox.shrink()),
                      SizedBox(
                        width: 92,
                        child: Text(
                          'На 100 г',
                          textAlign: TextAlign.right,
                          style: theme.textTheme.bodySmall!.copyWith(fontSize: 12),
                        ),
                      ),
                      SizedBox(
                        width: 92,
                        child: Text(
                          'На 1 порцию',
                          textAlign: TextAlign.right,
                          style: theme.textTheme.bodySmall!.copyWith(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  _KbjuRow(
                    label: 'Ккал',
                    per100: per100Factor == null ? null : portion.kcal * per100Factor,
                    perPortion: portion.kcal,
                  ),
                  _KbjuRow(
                    label: 'Белки, г',
                    per100: per100Factor == null ? null : portion.protein * per100Factor,
                    perPortion: portion.protein,
                  ),
                  _KbjuRow(
                    label: 'Жиры, г',
                    per100: per100Factor == null ? null : portion.fat * per100Factor,
                    perPortion: portion.fat,
                  ),
                  _KbjuRow(
                    label: 'Углеводы, г',
                    per100: per100Factor == null ? null : portion.carbs * per100Factor,
                    perPortion: portion.carbs,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    yieldGrams > 0
                        ? 'Расчёт на выход ${AppFormats.grams(yieldGrams)}.'
                        : 'Укажите выход порции или веса ингредиентов.',
                    style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _Section(
                title: 'Технология приготовления',
                children: [
                  TextFormField(
                    controller: _descriptionCtrl,
                    maxLines: 8,
                    minLines: 4,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      hintText: 'Пошаговое описание приготовления…',
                      alignLabelWithHint: true,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: _saving ? null : _save,
                icon: const Icon(LucideIcons.save, size: 18),
                label: Text(_saving ? 'Сохранение…' : 'Сохранить'),
              ),
              if (_isEditing) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.danger,
                    side: const BorderSide(color: AppColors.cardBorder),
                  ),
                  onPressed: _delete,
                  icon: const Icon(LucideIcons.trash2, size: 17),
                  label: const Text('Удалить рецепт'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Строка ингредиента: продукт (тап — смена), брутто (ввод), нетто (авторасчёт).
class _IngredientRow extends StatelessWidget {
  const _IngredientRow({
    required this.draft,
    required this.onChangeProduct,
    required this.onRemove,
    required this.nettoValidator,
  });

  final _IngredientDraft draft;
  final VoidCallback onChangeProduct;
  final VoidCallback onRemove;
  final String? Function(String?) nettoValidator;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final product = draft.product;
    final netto = draft.netto;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: InkWell(
            onTap: onChangeProduct,
            borderRadius: BorderRadius.circular(kRadiusButton),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    product.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium!.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                    ),
                  ),
                  Text(
                    'Отход ${AppFormats.percent(product.wastePercentFor(DateTime.now()))}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.number(theme.textTheme.bodySmall!)
                        .copyWith(fontSize: 12),
                  ),
                  if (draft.needsClarification)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(LucideIcons.helpCircle,
                            size: 14, color: AppColors.accentWarm),
                        const SizedBox(width: 4),
                        Text(
                          'Требует уточнения',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall!.copyWith(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.accentWarm,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 84,
          child: TextFormField(
            controller: draft.grossCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textAlign: TextAlign.right,
            style: AppTheme.number(theme.textTheme.bodyMedium!).copyWith(fontSize: 13.5),
            decoration: const InputDecoration(hintText: '0'),
            validator: nettoValidator,
          ),
        ),
        SizedBox(
          width: 76,
          child: Text(
            AppFormats.number(netto, decimals: 1),
            textAlign: TextAlign.right,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.number(theme.textTheme.bodyMedium!, bold: true)
                .copyWith(fontSize: 13),
          ),
        ),
        SizedBox(
          width: 40,
          child: IconButton(
            tooltip: 'Убрать ингредиент',
            visualDensity: VisualDensity.compact,
            icon: const Icon(LucideIcons.x, size: 16),
            onPressed: onRemove,
          ),
        ),
      ],
    );
  }
}

/// Строка таблицы КБЖУ: значение на 100 г и на 1 порцию справа.
class _KbjuRow extends StatelessWidget {
  const _KbjuRow({
    required this.label,
    required this.per100,
    required this.perPortion,
  });

  final String label;
  final double? per100;
  final double perPortion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = AppTheme.number(theme.textTheme.bodyMedium!).copyWith(fontSize: 13);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: theme.textTheme.bodyMedium!.copyWith(fontSize: 13)),
          ),
          SizedBox(
            width: 92,
            child: Text(
              per100 == null ? '—' : AppFormats.number(per100!, decimals: 1),
              textAlign: TextAlign.right,
              style: style,
            ),
          ),
          SizedBox(
            width: 92,
            child: Text(
              AppFormats.number(perPortion, decimals: 1),
              textAlign: TextAlign.right,
              style: AppTheme.number(theme.textTheme.bodyMedium!, bold: true)
                  .copyWith(fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: cardDecoration(),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: theme.textTheme.titleSmall!.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }
}

class _CalcCell extends StatelessWidget {
  const _CalcCell({required this.label, required this.value, this.accent = false});

  final String label;
  final String value;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.bodySmall!.copyWith(fontSize: 12)),
        const SizedBox(height: 1),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            maxLines: 1,
            style: AppTheme.number(
              theme.textTheme.bodyMedium!,
              bold: true,
            ).copyWith(
              fontSize: 13,
              color: accent ? AppColors.accent : AppColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
