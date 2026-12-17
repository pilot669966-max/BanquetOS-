import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/database_service.dart';
import '../../models/product.dart';
import '../../models/recipe.dart';
import '../../models/scan_results.dart';
import '../../services/gemini_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/formatters.dart';
import '../../utils/image_pick.dart';
import '../../widgets/scan_loading.dart';

/// Сканер рецептов (Этап 5): фото/скриншот рецепта -> Gemini ->
/// предпросмотр ТТК -> сохранение. Отсутствующие продукты создаются
/// автоматически со статусом «Не указана цена» (0.00 BYN).
class RecipeScanScreen extends StatefulWidget {
  const RecipeScanScreen({super.key});

  @override
  State<RecipeScanScreen> createState() => _RecipeScanScreenState();
}

class _RecipeScanScreenState extends State<RecipeScanScreen> {
  bool _loading = false;
  bool _saving = false;

  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _yieldCtrl = TextEditingController();
  final TextEditingController _descriptionCtrl = TextEditingController();
  RecipeCategory _category = RecipeCategory.hot;
  final List<_IngredientDraft> _ingredients = [];

  @override
  void dispose() {
    _nameCtrl.dispose();
    _yieldCtrl.dispose();
    _descriptionCtrl.dispose();
    for (final draft in _ingredients) {
      draft.dispose();
    }
    super.dispose();
  }

  Future<void> _pickAndScan(ImageSource source) async {
    final image = await pickScanImage(context, source);
    if (image == null || !mounted) return;
    setState(() => _loading = true);
    try {
      final scanned = await GeminiService.instance.scanRecipe(image);
      if (!mounted) return;
      _fillFrom(scanned);
      setState(() => _loading = false);
    } on GeminiException catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  void _fillFrom(ScannedRecipe scanned) {
    _nameCtrl.text = scanned.name;
    _category = scanned.category;
    final yieldGrams = scanned.yieldGrams > 0
        ? scanned.yieldGrams
        : scanned.ingredients.fold<double>(0, (sum, i) => sum + i.nettoGrams);
    _yieldCtrl.text = yieldGrams > 0 ? AppFormats.number(yieldGrams) : '';
    _descriptionCtrl.text = scanned.description;
    for (final draft in _ingredients) {
      draft.dispose();
    }
    _ingredients.clear();
    for (final ing in scanned.ingredients) {
      _ingredients.add(_IngredientDraft(
        nameCtrl: TextEditingController(text: ing.name),
        gramsCtrl: TextEditingController(
          text: ing.nettoGrams > 0 ? AppFormats.number(ing.nettoGrams) : '',
        ),
      ));
    }
  }

  void _addIngredient() {
    setState(() {
      _ingredients.add(_IngredientDraft(
        nameCtrl: TextEditingController(),
        gramsCtrl: TextEditingController(),
      ));
    });
  }

  void _removeIngredient(int index) {
    final draft = _ingredients.removeAt(index);
    draft.dispose();
    setState(() {});
  }

  /// Себестоимость 1 порции по текущим (возможно, отредактированным) данным.
  double get _cost {
    final db = DatabaseService.instance;
    var cost = 0.0;
    for (final draft in _ingredients) {
      final product = db.findProductByName(draft.nameCtrl.text);
      final grams = parseDecimal(draft.gramsCtrl.text) ?? 0;
      if (product != null && grams > 0) {
        cost += product.pricePerKgNetto * grams / 1000;
      }
    }
    return cost;
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Укажите название блюда')),
      );
      return;
    }
    final valid = _ingredients
        .where((d) => d.nameCtrl.text.trim().isNotEmpty)
        .toList();
    if (valid.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Добавьте хотя бы один ингредиент')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final db = DatabaseService.instance;
      final ingredients = <RecipeIngredient>[];
      var created = 0;
      for (final draft in valid) {
        final ingredientName = draft.nameCtrl.text.trim();
        var product = db.findProductByName(ingredientName);
        if (product == null) {
          // Правило SPEC: новый продукт создается со статусом «Не указана цена».
          product = Product(id: newId(), name: ingredientName, price: 0);
          await db.saveProduct(product);
          created++;
        }
        ingredients.add(RecipeIngredient(
          productId: product.id,
          productName: product.name,
          nettoGrams: parseDecimal(draft.gramsCtrl.text) ?? 0,
        ));
      }

      final settings = db.getSettings();
      final markup = settings.markupFor(_category);
      final salePrice = ((_cost * (1 + markup / 100)) * 100).roundToDouble() / 100;
      final yieldGrams = parseDecimal(_yieldCtrl.text) ??
          ingredients.fold<double>(0, (sum, i) => sum + i.nettoGrams);

      await db.saveRecipe(Recipe(
        id: newId(),
        name: name,
        category: _category,
        ingredients: ingredients,
        yieldGrams: yieldGrams,
        salePrice: salePrice,
        description: _descriptionCtrl.text.trim(),
      ));
      if (!mounted) return;
      Navigator.of(context).pop(created > 0
          ? 'Рецепт добавлен · создано продуктов: $created (без цены)'
          : 'Рецепт добавлен');
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось сохранить рецепт')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scanned = _nameCtrl.text.isNotEmpty || _ingredients.isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('Добавить рецепт сканером')),
      body: _loading
          ? const ScanLoading(text: 'Распознавание рецепта…')
          : scanned
              ? _buildPreview(theme)
              : _buildSourcePicker(theme),
    );
  }

  Widget _buildSourcePicker(ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        Container(
          decoration: cardDecoration(),
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Как это работает', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                '1. Сфотографируйте страницу рецепта или выберите скриншот.\n'
                '2. ИИ распознает название, категорию, ингредиенты с граммовками '
                'нетто и технологию приготовления.\n'
                '3. Проверьте карточку и сохраните. Продукты, которых нет в базе, '
                'будут созданы со статусом «Не указана цена».',
                style: theme.textTheme.bodyMedium!.copyWith(height: 1.4),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ElevatedButton.icon(
          onPressed: () => _pickAndScan(ImageSource.camera),
          icon: const Icon(LucideIcons.camera, size: 18),
          label: const Text('Сфотографировать рецепт'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => _pickAndScan(ImageSource.gallery),
          icon: const Icon(LucideIcons.image, size: 17),
          label: const Text('Выбрать из галереи'),
        ),
      ],
    );
  }

  Widget _buildPreview(ThemeData theme) {
    final db = DatabaseService.instance;
    final cost = _cost;
    final markup = db.getSettings().markupFor(_category);
    final salePrice = cost * (1 + markup / 100);
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
            children: [
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(labelText: 'Название блюда'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: DropdownButtonFormField<RecipeCategory>(
                      initialValue: _category,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Категория'),
                      items: [
                        for (final category in RecipeCategory.values)
                          DropdownMenuItem(
                            value: category,
                            child: Text(category.label, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (value) => setState(() => _category = value ?? _category),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _yieldCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Выход, г'),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text('Ингредиенты (нетто на 1 порцию)', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              for (var i = 0; i < _ingredients.length; i++) ...[
                _buildIngredientRow(theme, i),
                const SizedBox(height: 6),
              ],
              OutlinedButton.icon(
                onPressed: _addIngredient,
                icon: const Icon(LucideIcons.plus, size: 16),
                label: const Text('Добавить ингредиент'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _descriptionCtrl,
                maxLines: 6,
                minLines: 3,
                decoration: const InputDecoration(labelText: 'Технология приготовления'),
              ),
              const SizedBox(height: 10),
              Container(
                decoration: cardDecoration(),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Себестоимость порции',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    Text(
                      AppFormats.money(cost),
                      style: AppTheme.number(theme.textTheme.bodyMedium!),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'Цена продажи',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      AppFormats.money(salePrice),
                      style: AppTheme.total(context),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _saving ? null : _save,
              icon: const Icon(LucideIcons.save, size: 18),
              label: Text(_saving ? 'Сохранение…' : 'Сохранить рецепт'),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildIngredientRow(ThemeData theme, int index) {
    final draft = _ingredients[index];
    final match = DatabaseService.instance.findProductByName(draft.nameCtrl.text);
    final small = theme.textTheme.bodySmall!;
    return Container(
      decoration: cardDecoration(),
      padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  controller: draft.nameCtrl,
                  style: theme.textTheme.bodyMedium!.copyWith(fontSize: 13.5),
                  decoration: const InputDecoration(
                    hintText: 'Продукт',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    constraints: BoxConstraints(minHeight: 36),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 2),
                Text(
                  match == null
                      ? 'Будет создан в базе (без цены)'
                      : 'В базе: ${match.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: small.copyWith(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: match == null ? AppColors.accentWarm : AppColors.accent,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 84,
            child: TextFormField(
              controller: draft.gramsCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              textAlign: TextAlign.right,
              style: AppTheme.number(theme.textTheme.bodyMedium!).copyWith(fontSize: 13.5),
              decoration: const InputDecoration(
                labelText: 'Нетто, г',
                isDense: true,
                contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                constraints: BoxConstraints(minHeight: 36),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          IconButton(
            tooltip: 'Убрать ингредиент',
            visualDensity: VisualDensity.compact,
            onPressed: () => _removeIngredient(index),
            icon: const Icon(LucideIcons.x, size: 16, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _IngredientDraft {
  _IngredientDraft({required this.nameCtrl, required this.gramsCtrl});

  final TextEditingController nameCtrl;
  final TextEditingController gramsCtrl;

  void dispose() {
    nameCtrl.dispose();
    gramsCtrl.dispose();
  }
}